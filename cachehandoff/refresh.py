import argparse
from contextlib import closing
from hashlib import sha256
import json
import os
import sys
from uuid import uuid4

import mysql.connector
import oracledb


def fingerprint(rows, digest):
    for row in rows:
        digest.update((json.dumps(row, ensure_ascii=False) + "\n").encode("utf-8"))


def verify_stage(cursor, batch_size):
    cursor.execute("SELECT order_id, status, total_cents FROM order_cache_stage ORDER BY order_id")
    digest = sha256()
    row_count = 0
    while rows := cursor.fetchmany(batch_size):
        fingerprint(rows, digest)
        row_count += len(rows)
    return row_count, digest.hexdigest()


def refresh(args, database):
    with closing(database.cursor()) as target:
        target.execute("SELECT GET_LOCK(%s, 0)", (f"{database.database}.cachehandoff_refresh",))
        if target.fetchone()[0] != 1:
            raise RuntimeError("another refresh holds the MySQL cache lock")

        target.execute("SET SESSION lock_wait_timeout = 5")
        target.execute("DROP TABLE IF EXISTS order_cache_stage, cache_generation_stage")
        target.execute("CREATE TABLE order_cache_stage LIKE order_cache")
        target.execute("CREATE TABLE cache_generation_stage LIKE cache_generation")

        digest = sha256()
        row_count = 0
        with oracledb.connect(
            user=os.environ["ORACLE_USER"],
            password=os.environ["ORACLE_PASSWORD"],
            dsn=os.environ["ORACLE_DSN"],
        ) as oracle, oracle.cursor() as source:
            source.arraysize = args.batch_size
            source.execute("SET TRANSACTION READ ONLY")
            source.execute("SELECT CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS TIMESTAMP) FROM dual")
            source_started = source.fetchone()[0]
            source.execute("SELECT order_id, status, total_cents FROM orders_demo ORDER BY order_id")
            while rows := source.fetchmany(args.batch_size):
                target.executemany(
                    "INSERT INTO order_cache_stage (order_id, status, total_cents) VALUES (%s, %s, %s)",
                    rows,
                )
                database.commit()
                fingerprint(rows, digest)
                row_count += len(rows)
                if args.fail_after_first_batch:
                    raise RuntimeError("simulated failure after the first committed staging batch")

        checksum = digest.hexdigest()
        if verify_stage(target, args.batch_size) != (row_count, checksum):
            raise RuntimeError("staging rows differ from the Oracle extract")

        generation = uuid4().hex
        target.execute(
            "INSERT INTO cache_generation_stage VALUES (%s, %s, %s, %s)",
            (generation, source_started, row_count, checksum),
        )
        database.commit()
        target.execute("DROP TABLE IF EXISTS order_cache_previous, cache_generation_previous")
        target.execute("""
            RENAME TABLE order_cache TO order_cache_previous,
                         order_cache_stage TO order_cache,
                         cache_generation TO cache_generation_previous,
                         cache_generation_stage TO cache_generation
        """)
        print(f"Published {generation} with {row_count} rows, sha256={checksum}")


def main():
    parser = argparse.ArgumentParser(description="Publish an Oracle snapshot to a MySQL read cache")
    parser.add_argument("--batch-size", type=int, default=500)
    parser.add_argument("--fail-after-first-batch", action="store_true", help="inject a lab failure")
    args = parser.parse_args()
    if args.batch_size < 1:
        parser.error("--batch-size must be positive")

    try:
        with closing(mysql.connector.connect(
            host=os.environ["MYSQL_HOST"],
            database=os.environ["MYSQL_DATABASE"],
            user=os.environ["MYSQL_USER"],
            password=os.environ["MYSQL_PASSWORD"],
            connection_timeout=10,
        )) as database:
            refresh(args, database)
    except (KeyError, RuntimeError, mysql.connector.Error, oracledb.Error) as error:
        print(f"Refresh failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

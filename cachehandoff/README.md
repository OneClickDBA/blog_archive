# CacheHandoff · Oracle-backed MySQL read cache

CacheHandoff is Jorge Holgado Alvarez’s runnable reconstruction of an earlier Oracle-to-MySQL cache, using invented transactions and a minimal schema. It uses Oracle Database Free 23, MySQL 8.4 with InnoDB, Python 3.12, and Docker Compose.

[OneClickDBA case study](https://oneclickdba.com/blog/cachehandoff/)

## Run the lab

Copy `.env.example` to `.env` and fill in the four passwords with values for this lab. Use passwords with upper- and lowercase letters and digits for the Oracle image. Containers communicate over the Compose network. Neither database publishes a host port.

```bash
docker compose up -d --wait
docker compose run --build --rm refresh
```

Open a MySQL prompt with `docker compose exec mysql mysql -u cachehandoff_loader -p cachehandoff` and enter `MYSQL_APP_PASSWORD`. Run these queries to establish the first generation.

```sql
SELECT generation_id, row_count, content_sha256,
       source_read_started_utc,
       TIMESTAMPDIFF(SECOND, source_read_started_utc, UTC_TIMESTAMP(6)) AS age_seconds
FROM cache_generation;

SELECT order_id, status, total_cents FROM order_cache ORDER BY order_id;
```

The seeded cache contains IDs 101, 102 and 103. `age_seconds` estimates time since the source extraction started and assumes synchronized database clocks. Keep the generation ID and checksum for the failure test.

## Interrupt a refresh

Open SQL*Plus with `docker compose exec oracle sqlplus /nolog`, run `CONNECT cachehandoff_source@//localhost:1521/FREEPDB1`, and enter `ORACLE_APP_PASSWORD`. Commit a change that preserves the source row count.

```sql
UPDATE orders_demo SET status = 'SHIPPED' WHERE order_id = 101;
DELETE FROM orders_demo WHERE order_id = 103;
INSERT INTO orders_demo VALUES (104, 'NEW', 1750);
COMMIT;
```

Simulate a failure after one row has been committed to staging.

```bash
docker compose run --rm refresh --batch-size 1 --fail-after-first-batch
```

The command exits with status 1. Repeat the two MySQL reader queries. The previous generation, checksum, and IDs 101, 102 and 103 are still visible. `SELECT COUNT(*) FROM order_cache_stage;` should show one staged row. Then retry normally.

```bash
docker compose run --rm refresh
```

The generation and checksum should change, and the reader should see IDs 101, 102 and 104. ID 101 is now `SHIPPED`. The row count remains three. The failed candidate was discarded at the start of the retry.

## Publication boundary

The loader reads Oracle in a read-only transaction and copies batches into a MySQL staging table. It compares an ordered SHA-256 digest and a row count against the staged rows. A single MySQL `RENAME TABLE` moves the cache and its generation metadata together. A named lock on the writer serializes refreshes. The previous generation remains in the `_previous` tables until a later verified refresh reaches the swap step. A MySQL session with a long-running reader transaction can delay the metadata lock. This lab bounds that wait to five seconds.

For a consistent comparison across multiple queries while another refresh may publish, read the metadata and the cache inside the same MySQL transaction. The digest covers this lab’s three columns and ordering. Comparing two stored digest values on a replicated deployment proves that the visible generations match. Checking for later corruption or local writes requires hashing the reader’s actual rows again.

The historical system also used MySQL replication. The Compose lab has one MySQL writer. On an existing replica, query `cache_generation` on both endpoints and use `SHOW REPLICA STATUS\G` to inspect apply health. Compare the generation IDs to see whether the replica has received the publication. Compare the replica’s visible source-read timestamp with current time to estimate the age its users see. Replication setup depends on how the reader was seeded and is outside this lab.

`docker compose down` stops the lab and retains its two named volumes.

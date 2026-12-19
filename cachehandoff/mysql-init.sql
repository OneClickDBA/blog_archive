USE cachehandoff;

CREATE TABLE order_cache (
    order_id BIGINT PRIMARY KEY,
    status VARCHAR(16) NOT NULL,
    total_cents BIGINT NOT NULL
) ENGINE=InnoDB;

CREATE TABLE cache_generation (
    generation_id CHAR(32) PRIMARY KEY,
    source_read_started_utc DATETIME(6) NOT NULL,
    row_count BIGINT UNSIGNED NOT NULL,
    content_sha256 CHAR(64) NOT NULL
) ENGINE=InnoDB;

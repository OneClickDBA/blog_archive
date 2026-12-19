WHENEVER SQLERROR EXIT SQL.SQLCODE
ALTER SESSION SET CONTAINER = FREEPDB1;

CREATE TABLE cachehandoff_source.orders_demo (
    order_id NUMBER(10,0) PRIMARY KEY,
    status VARCHAR2(16 CHAR) NOT NULL,
    total_cents NUMBER(10,0) NOT NULL
);

INSERT INTO cachehandoff_source.orders_demo VALUES (101, 'NEW', 1250);
INSERT INTO cachehandoff_source.orders_demo VALUES (102, 'SHIPPED', 2599);
INSERT INTO cachehandoff_source.orders_demo VALUES (103, 'NEW', 499);
COMMIT;

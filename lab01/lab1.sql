-- =========================================================
-- Лабораторная работа №1
-- Проектирование реляционной схемы маркетплейса (вариант 2)
-- СУБД: PostgreSQL 18
-- =========================================================

ROLLBACK;

-- Очистка в порядке, обратном зависимостям
DROP TABLE IF EXISTS price_log CASCADE;
DROP TABLE IF EXISTS shipments CASCADE;
DROP TABLE IF EXISTS feedback CASCADE;
DROP TABLE IF EXISTS invoices CASCADE;
DROP TABLE IF EXISTS purchase_items CASCADE;
DROP TABLE IF EXISTS purchases CASCADE;
DROP TABLE IF EXISTS delivery_addresses CASCADE;
DROP TABLE IF EXISTS basket_items CASCADE;
DROP TABLE IF EXISTS baskets CASCADE;
DROP TABLE IF EXISTS stock_balances CASCADE;
DROP TABLE IF EXISTS goods CASCADE;
DROP TABLE IF EXISTS catalog_groups CASCADE;
DROP TABLE IF EXISTS merchants CASCADE;
DROP TABLE IF EXISTS accounts CASCADE;

-- =========================================================
-- 1. Аккаунты покупателей
-- =========================================================
CREATE TABLE accounts (
    account_id    BIGINT GENERATED ALWAYS AS IDENTITY,
    login         TEXT        NOT NULL,
    pass_hash     TEXT        NOT NULL,
    given_name    TEXT        NOT NULL,
    family_name   TEXT        NOT NULL,
    registered_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT pk_accounts PRIMARY KEY (account_id),
    CONSTRAINT uq_accounts_login UNIQUE (login),
    CONSTRAINT ck_accounts_login_len CHECK (char_length(login) >= 4)
);

-- =========================================================
-- 2. Магазины (продавцы). Один аккаунт — не более одного магазина
-- =========================================================
CREATE TABLE merchants (
    merchant_id      BIGINT GENERATED ALWAYS AS IDENTITY,
    owner_account_id BIGINT      NOT NULL,
    shop_name        TEXT        NOT NULL,
    about            TEXT,
    opened_at        TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT pk_merchants PRIMARY KEY (merchant_id),
    CONSTRAINT uq_merchants_owner UNIQUE (owner_account_id),
    CONSTRAINT uq_merchants_name UNIQUE (shop_name),
    CONSTRAINT fk_merchants_owner FOREIGN KEY (owner_account_id)
        REFERENCES accounts (account_id)
        ON DELETE RESTRICT ON UPDATE CASCADE
);

-- =========================================================
-- 3. Каталог: иерархический справочник групп товаров
-- =========================================================
CREATE TABLE catalog_groups (
    group_id        BIGINT GENERATED ALWAYS AS IDENTITY,
    parent_group_id BIGINT,
    group_name      TEXT NOT NULL,

    CONSTRAINT pk_catalog_groups PRIMARY KEY (group_id),
    CONSTRAINT uq_catalog_groups_name UNIQUE (group_name),
    CONSTRAINT fk_catalog_groups_parent FOREIGN KEY (parent_group_id)
        REFERENCES catalog_groups (group_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_catalog_groups_self CHECK
        (parent_group_id IS NULL OR parent_group_id <> group_id)
);

-- =========================================================
-- 4. Товары
-- =========================================================
CREATE TABLE goods (
    good_id     BIGINT GENERATED ALWAYS AS IDENTITY,
    merchant_id BIGINT        NOT NULL,
    group_id    BIGINT        NOT NULL,
    good_name   TEXT          NOT NULL,
    details     TEXT,
    unit_price  NUMERIC(12,2) NOT NULL,
    available   BOOLEAN       NOT NULL DEFAULT TRUE,
    created_at  TIMESTAMPTZ   NOT NULL DEFAULT now(),

    CONSTRAINT pk_goods PRIMARY KEY (good_id),
    CONSTRAINT fk_goods_merchant FOREIGN KEY (merchant_id)
        REFERENCES merchants (merchant_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_goods_group FOREIGN KEY (group_id)
        REFERENCES catalog_groups (group_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_goods_price CHECK (unit_price > 0)
);

-- =========================================================
-- 5. Складские остатки (1:1 к товару)
-- =========================================================
CREATE TABLE stock_balances (
    good_id     BIGINT      NOT NULL,
    on_hand     INTEGER     NOT NULL DEFAULT 0,
    last_change TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT pk_stock_balances PRIMARY KEY (good_id),
    CONSTRAINT fk_stock_balances_good FOREIGN KEY (good_id)
        REFERENCES goods (good_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT ck_stock_balances_on_hand CHECK (on_hand >= 0)
);

-- =========================================================
-- 6. Корзины
-- =========================================================
CREATE TABLE baskets (
    basket_id  BIGINT GENERATED ALWAYS AS IDENTITY,
    account_id BIGINT      NOT NULL,
    state      TEXT        NOT NULL DEFAULT 'open',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT pk_baskets PRIMARY KEY (basket_id),
    CONSTRAINT fk_baskets_account FOREIGN KEY (account_id)
        REFERENCES accounts (account_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT ck_baskets_state CHECK
        (state IN ('open', 'converted', 'dropped'))
);

-- =========================================================
-- 7. Позиции корзин (M:N между корзинами и товарами)
-- =========================================================
CREATE TABLE basket_items (
    basket_id BIGINT      NOT NULL,
    good_id   BIGINT      NOT NULL,
    qty       INTEGER     NOT NULL,
    put_at    TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT pk_basket_items PRIMARY KEY (basket_id, good_id),
    CONSTRAINT fk_basket_items_basket FOREIGN KEY (basket_id)
        REFERENCES baskets (basket_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT fk_basket_items_good FOREIGN KEY (good_id)
        REFERENCES goods (good_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_basket_items_qty CHECK (qty > 0)
);

-- =========================================================
-- 8. Адреса доставки
-- =========================================================
CREATE TABLE delivery_addresses (
    address_id BIGINT GENERATED ALWAYS AS IDENTITY,
    account_id BIGINT NOT NULL,
    town       TEXT   NOT NULL,
    line1      TEXT   NOT NULL,
    building   TEXT   NOT NULL,
    flat       TEXT,
    zip_code   TEXT,

    CONSTRAINT pk_delivery_addresses PRIMARY KEY (address_id),
    CONSTRAINT fk_delivery_addresses_account FOREIGN KEY (account_id)
        REFERENCES accounts (account_id)
        ON DELETE CASCADE ON UPDATE CASCADE
);

-- =========================================================
-- 9. Заказы (покупки)
-- =========================================================
CREATE TABLE purchases (
    purchase_id BIGINT GENERATED ALWAYS AS IDENTITY,
    account_id  BIGINT      NOT NULL,
    address_id  BIGINT,
    state       TEXT        NOT NULL DEFAULT 'created',
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT pk_purchases PRIMARY KEY (purchase_id),
    CONSTRAINT fk_purchases_account FOREIGN KEY (account_id)
        REFERENCES accounts (account_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_purchases_address FOREIGN KEY (address_id)
        REFERENCES delivery_addresses (address_id)
        ON DELETE SET NULL ON UPDATE CASCADE,
    CONSTRAINT ck_purchases_state CHECK
        (state IN ('created', 'paid', 'packing', 'sent', 'completed', 'cancelled'))
);

-- =========================================================
-- 10. Позиции заказов (M:N между заказами и товарами)
-- =========================================================
CREATE TABLE purchase_items (
    purchase_id       BIGINT        NOT NULL,
    good_id           BIGINT        NOT NULL,
    qty               INTEGER       NOT NULL,
    price_at_purchase NUMERIC(12,2) NOT NULL,

    CONSTRAINT pk_purchase_items PRIMARY KEY (purchase_id, good_id),
    CONSTRAINT fk_purchase_items_purchase FOREIGN KEY (purchase_id)
        REFERENCES purchases (purchase_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT fk_purchase_items_good FOREIGN KEY (good_id)
        REFERENCES goods (good_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_purchase_items_qty CHECK (qty > 0),
    CONSTRAINT ck_purchase_items_price CHECK (price_at_purchase > 0)
);

-- =========================================================
-- 11. Счета (1:1 к заказу)
-- =========================================================
CREATE TABLE invoices (
    invoice_id  BIGINT GENERATED ALWAYS AS IDENTITY,
    purchase_id BIGINT        NOT NULL,
    total       NUMERIC(12,2) NOT NULL,
    state       TEXT          NOT NULL DEFAULT 'waiting',
    settled_at  TIMESTAMPTZ,

    CONSTRAINT pk_invoices PRIMARY KEY (invoice_id),
    CONSTRAINT uq_invoices_purchase UNIQUE (purchase_id),
    CONSTRAINT fk_invoices_purchase FOREIGN KEY (purchase_id)
        REFERENCES purchases (purchase_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT ck_invoices_total CHECK (total > 0),
    CONSTRAINT ck_invoices_state CHECK
        (state IN ('waiting', 'settled', 'declined', 'refunded'))
);

-- =========================================================
-- 12. Отзывы. Один аккаунт оставляет один отзыв на товар
-- =========================================================
CREATE TABLE feedback (
    feedback_id BIGINT GENERATED ALWAYS AS IDENTITY,
    account_id  BIGINT      NOT NULL,
    good_id     BIGINT      NOT NULL,
    stars       INTEGER     NOT NULL,
    comment     TEXT,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT pk_feedback PRIMARY KEY (feedback_id),
    CONSTRAINT uq_feedback_account_good UNIQUE (account_id, good_id),
    CONSTRAINT fk_feedback_account FOREIGN KEY (account_id)
        REFERENCES accounts (account_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT fk_feedback_good FOREIGN KEY (good_id)
        REFERENCES goods (good_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT ck_feedback_stars CHECK (stars BETWEEN 1 AND 5)
);

-- =========================================================
-- 13. Отгрузки (1:1 к заказу)
-- =========================================================
CREATE TABLE shipments (
    shipment_id BIGINT GENERATED ALWAYS AS IDENTITY,
    purchase_id BIGINT NOT NULL,
    address_id  BIGINT,
    state       TEXT   NOT NULL DEFAULT 'new',
    track_no    TEXT,
    sent_at     TIMESTAMPTZ,
    delivered_at TIMESTAMPTZ,

    CONSTRAINT pk_shipments PRIMARY KEY (shipment_id),
    CONSTRAINT uq_shipments_purchase UNIQUE (purchase_id),
    CONSTRAINT uq_shipments_track UNIQUE (track_no),
    CONSTRAINT fk_shipments_purchase FOREIGN KEY (purchase_id)
        REFERENCES purchases (purchase_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT fk_shipments_address FOREIGN KEY (address_id)
        REFERENCES delivery_addresses (address_id)
        ON DELETE SET NULL ON UPDATE CASCADE,
    CONSTRAINT ck_shipments_state CHECK
        (state IN ('new', 'packed', 'in_transit', 'delivered', 'returned'))
);

-- =========================================================
-- Лабораторная работа №7. Итоговый проект (вариант 2)
-- Воспроизводимая сборка БД маркетплейса marketplace_v2_final
-- =========================================================

-- =========================================================
-- 0. Полная очистка объектов проекта
-- =========================================================
ROLLBACK;

DROP MATERIALIZED VIEW IF EXISTS mv_group_sales CASCADE;
DROP VIEW IF EXISTS v_merchant_revenue CASCADE;
DROP VIEW IF EXISTS v_goods_without_feedback CASCADE;
DROP VIEW IF EXISTS v_group_stats CASCADE;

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

DROP FUNCTION IF EXISTS create_purchase(BIGINT, BIGINT, BIGINT[], INTEGER[]) CASCADE;
DROP FUNCTION IF EXISTS merchant_revenue(BIGINT, DATE, DATE) CASCADE;
DROP FUNCTION IF EXISTS fn_log_price_change() CASCADE;
DROP FUNCTION IF EXISTS fn_recalc_good_rating() CASCADE;

-- =========================================================
-- 1. Схема в 3НФ: 14 таблиц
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

CREATE TABLE goods (
    good_id     BIGINT GENERATED ALWAYS AS IDENTITY,
    merchant_id BIGINT        NOT NULL,
    group_id    BIGINT        NOT NULL,
    good_name   TEXT          NOT NULL,
    details     TEXT,
    unit_price  NUMERIC(12,2) NOT NULL,
    available   BOOLEAN       NOT NULL DEFAULT TRUE,
    rating      NUMERIC(3,2)  NOT NULL DEFAULT 0,
    specs       JSONB,
    created_at  TIMESTAMPTZ   NOT NULL DEFAULT now(),

    CONSTRAINT pk_goods PRIMARY KEY (good_id),
    CONSTRAINT fk_goods_merchant FOREIGN KEY (merchant_id)
        REFERENCES merchants (merchant_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_goods_group FOREIGN KEY (group_id)
        REFERENCES catalog_groups (group_id)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_goods_price CHECK (unit_price > 0),
    CONSTRAINT ck_goods_rating CHECK (rating BETWEEN 0 AND 5)
);

CREATE TABLE price_log (
    log_id       BIGINT GENERATED ALWAYS AS IDENTITY,
    good_id      BIGINT        NOT NULL,
    price_before NUMERIC(12,2) NOT NULL,
    price_after  NUMERIC(12,2) NOT NULL,
    logged_at    TIMESTAMPTZ   NOT NULL DEFAULT now(),
    logged_by    TEXT          NOT NULL DEFAULT current_user,

    CONSTRAINT pk_price_log PRIMARY KEY (log_id),
    CONSTRAINT fk_price_log_good FOREIGN KEY (good_id)
        REFERENCES goods (good_id)
        ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT ck_price_log_prices CHECK (price_before > 0 AND price_after > 0)
);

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

CREATE TABLE shipments (
    shipment_id  BIGINT GENERATED ALWAYS AS IDENTITY,
    purchase_id  BIGINT NOT NULL,
    address_id   BIGINT,
    state        TEXT   NOT NULL DEFAULT 'new',
    track_no     TEXT,
    sent_at      TIMESTAMPTZ,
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

-- =========================================================
-- 2. Согласованное наполнение данными
-- =========================================================
SELECT setseed(0.42);

BEGIN;

INSERT INTO accounts (login, pass_hash, given_name, family_name, registered_at)
SELECT
    'buyer' || lpad(g::text, 3, '0'),
    'sha256_' || md5(g::text),
    'Имя' || g,
    'Фамилия' || g,
    now() - ((g % 90) || ' days')::interval
FROM generate_series(1, 120) AS g;

INSERT INTO merchants (owner_account_id, shop_name, about)
SELECT
    g,
    'Магазин ' || lpad(g::text, 2, '0'),
    CASE WHEN g % 4 = 0 THEN NULL ELSE 'Ассортимент магазина №' || g END
FROM generate_series(1, 12) AS g;

INSERT INTO catalog_groups (group_id, parent_group_id, group_name)
OVERRIDING SYSTEM VALUE
VALUES
    (1,  NULL, 'Электроника'),
    (2,  NULL, 'Дом и кухня'),
    (3,  NULL, 'Книги и хобби'),
    (4,  NULL, 'Одежда и стиль'),
    (5,  1,    'Смартфоны'),
    (6,  1,    'Ноутбуки'),
    (7,  1,    'Аудиотехника'),
    (8,  2,    'Кухня'),
    (9,  2,    'Освещение'),
    (10, 3,    'Художественная литература'),
    (11, 3,    'Настольные игры'),
    (12, 4,    'Верхняя одежда');

SELECT setval(pg_get_serial_sequence('catalog_groups', 'group_id'), 12, TRUE);

-- Группы товаров сразу распределены циклическим сдвигом:
-- в каждой группе 125 товаров и все 12 магазинов.
INSERT INTO goods
    (merchant_id, group_id, good_name, details, unit_price, available, created_at)
SELECT
    ((g - 1) % 12) + 1,
    ((((g - 1) / 12) + ((g - 1) % 12)) % 12) + 1,
    CASE g % 5
        WHEN 0 THEN 'Позиция '
        WHEN 1 THEN 'Модель '
        WHEN 2 THEN 'Изделие '
        WHEN 3 THEN 'Комплект '
        ELSE        'Набор '
    END || g,
    CASE WHEN g % 6 = 0 THEN NULL ELSE 'Описание товара №' || g END,
    ROUND((1500 + random() * 28500)::numeric, 2),
    (g % 13 <> 0),
    now() - ((g % 120) || ' days')::interval
FROM generate_series(1, 1500) AS g;

INSERT INTO stock_balances (good_id, on_hand, last_change)
SELECT
    g,
    (25 + random() * 55)::integer,
    now() - ((g % 30) || ' days')::interval
FROM generate_series(1, 1500) AS g;

INSERT INTO baskets (account_id, state, created_at)
SELECT
    g,
    CASE g % 4
        WHEN 0 THEN 'dropped'
        WHEN 1 THEN 'open'
        WHEN 2 THEN 'converted'
        ELSE        'open'
    END,
    now() - ((g % 30) || ' days')::interval
FROM generate_series(1, 120) AS g;

INSERT INTO basket_items (basket_id, good_id, qty, put_at)
SELECT
    b.g,
    ((b.g * 11 + n * 29 - 1) % 1500) + 1,
    (n % 3) + 1,
    now() - ((b.g % 14) || ' days')::interval
FROM generate_series(1, 120) AS b(g)
CROSS JOIN generate_series(1, 3) AS n;

INSERT INTO delivery_addresses
    (account_id, town, line1, building, flat, zip_code)
SELECT
    g,
    CASE g % 4
        WHEN 0 THEN 'Москва'
        WHEN 1 THEN 'Санкт-Петербург'
        WHEN 2 THEN 'Казань'
        ELSE        'Екатеринбург'
    END,
    'Улица ' || ((g % 25) + 1),
    ((g % 60) + 1)::text,
    CASE WHEN g % 5 = 0 THEN NULL ELSE ((g % 90) + 1)::text END,
    (100000 + ((g * 7919) % 899999))::text
FROM generate_series(1, 120) AS g;

-- Заказы сразу распределены по 150 дням, как после ЛР4
INSERT INTO purchases (account_id, address_id, state, created_at)
SELECT
    ((g - 1) % 120) + 1,
    ((g - 1) % 120) + 1,
    CASE g % 6
        WHEN 0 THEN 'completed'
        WHEN 1 THEN 'sent'
        WHEN 2 THEN 'packing'
        WHEN 3 THEN 'paid'
        WHEN 4 THEN 'created'
        ELSE        'cancelled'
    END,
    date_trunc('day', now())
        - ((g % 150) || ' days')::interval
        + ((g % 9) || ' hours')::interval
FROM generate_series(1, 1200) AS g;

INSERT INTO purchase_items (purchase_id, good_id, qty, price_at_purchase)
SELECT
    p.purchase_id,
    g.good_id,
    ((p.purchase_id + n) % 3) + 1,
    g.unit_price
FROM purchases AS p
CROSS JOIN generate_series(1, 3) AS n
INNER JOIN goods AS g
    ON g.good_id = ((p.purchase_id * 5 + n * 23 - 1) % 1500) + 1;

INSERT INTO invoices (purchase_id, total, state, settled_at)
SELECT
    p.purchase_id,
    t.total,
    CASE
        WHEN p.state IN ('completed', 'sent', 'paid') THEN 'settled'
        WHEN p.state = 'cancelled'                     THEN 'declined'
        ELSE                                                'waiting'
    END,
    CASE
        WHEN p.state IN ('completed', 'sent', 'paid')
            THEN p.created_at + interval '3 hours'
        ELSE NULL
    END
FROM purchases AS p
INNER JOIN (
    SELECT purchase_id, SUM(qty * price_at_purchase) AS total
    FROM purchase_items
    GROUP BY purchase_id
) AS t ON t.purchase_id = p.purchase_id;

INSERT INTO shipments
    (purchase_id, address_id, state, track_no, sent_at, delivered_at)
SELECT
    p.purchase_id,
    p.address_id,
    CASE p.state
        WHEN 'completed' THEN 'delivered'
        WHEN 'sent'      THEN 'in_transit'
        WHEN 'packing'   THEN 'packed'
        ELSE                  'new'
    END,
    'TRK-' || lpad(p.purchase_id::text, 6, '0'),
    CASE
        WHEN p.state IN ('completed', 'sent')
            THEN p.created_at + interval '1 day'
        ELSE NULL
    END,
    CASE
        WHEN p.state = 'completed'
            THEN p.created_at + interval '3 days'
        ELSE NULL
    END
FROM purchases AS p;

INSERT INTO feedback (account_id, good_id, stars, comment, created_at)
SELECT
    ((g * 7 - 1) % 120) + 1,
    g,
    (g % 5) + 1,
    CASE WHEN g % 4 = 0 THEN NULL ELSE 'Отзыв на товар №' || g END,
    now() - ((g % 60) || ' days')::interval
FROM generate_series(1, 600) AS g;

-- JSONB-характеристики по группам
UPDATE goods
SET specs = CASE
    WHEN group_id = 5 THEN jsonb_build_object(
        'brand', (ARRAY['Aurora', 'Kite', 'Nova', 'Orbit'])[(good_id % 4) + 1],
        'screen_in', ROUND((6.1 + (good_id % 8) * 0.1)::numeric, 1),
        'storage_gb', (ARRAY[64, 128, 256, 512])[(good_id % 4) + 1],
        'color', (ARRAY['black', 'white', 'blue', 'green', 'red'])[(good_id % 5) + 1],
        'size', jsonb_build_object(
            'width_mm', 70 + (good_id % 18),
            'height_mm', 145 + (good_id % 25)
        ),
        'warranty_months', CASE WHEN good_id % 2 = 0 THEN 24 ELSE 12 END
    )
    WHEN group_id = 6 THEN jsonb_build_object(
        'brand', (ARRAY['Aurora', 'Kite', 'Nova', 'Orbit'])[(good_id % 4) + 1],
        'ram_gb', (ARRAY[8, 16, 32])[(good_id % 3) + 1],
        'cpu', (ARRAY['Core i5', 'Core i7', 'Ryzen 7'])[(good_id % 3) + 1],
        'screen_in', ROUND((13.3 + (good_id % 6) * 0.3)::numeric, 1),
        'color', (ARRAY['black', 'silver'])[(good_id % 2) + 1],
        'warranty_months', 24
    )
    WHEN group_id IN (3, 10) THEN jsonb_build_object(
        'author', 'Автор ' || ((good_id % 15) + 1),
        'pages', 120 + (good_id % 380),
        'year', 1985 + (good_id % 40),
        'cover', (ARRAY['твёрдая', 'мягкая'])[(good_id % 2) + 1]
    )
    WHEN group_id = 11 THEN jsonb_build_object(
        'players_min', (good_id % 3) + 2,
        'age_from', (ARRAY[5, 6, 8, 10, 12])[(good_id % 5) + 1],
        'color', (ARRAY['black', 'white', 'blue', 'green', 'red'])[(good_id % 5) + 1]
    )
    ELSE jsonb_build_object(
        'color', (ARRAY['black', 'white', 'blue', 'green', 'red'])[(good_id % 5) + 1],
        'weight_g', 200 + (good_id % 1800),
        'material', (ARRAY['хлопок', 'полиэстер', 'кожа', 'металл', 'дерево'])[(good_id % 5) + 1]
    )
END;

-- Первичный расчёт рейтинга по отзывам
UPDATE goods AS g
SET rating = COALESCE(
    (SELECT ROUND(AVG(f.stars), 2) FROM feedback AS f WHERE f.good_id = g.good_id),
    0
);

COMMIT;

-- Опорные данные для дальнейших разделов
SELECT
    (SELECT COUNT(*) FROM goods)          AS goods_total,
    (SELECT COUNT(*) FROM purchases)      AS purchases_total,
    (SELECT COUNT(*) FROM purchase_items) AS purchase_items_total,
    (SELECT COUNT(*) FROM feedback)       AS feedback_total;

SELECT
    COUNT(*)                         AS purchases_total,
    COUNT(DISTINCT created_at::date) AS distinct_days,
    MIN(created_at)::date            AS first_day,
    MAX(created_at)::date            AS last_day
FROM purchases;

-- =========================================================
-- 3. Серверная логика: функции и триггеры
-- =========================================================
CREATE OR REPLACE FUNCTION create_purchase(
    p_account_id BIGINT,
    p_address_id BIGINT,
    p_good_ids   BIGINT[],
    p_qtys       INTEGER[]
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_purchase_id BIGINT;
    v_total       NUMERIC(14,2) := 0;
    v_count       INTEGER;
    v_i           INTEGER;
    v_good_id     BIGINT;
    v_qty         INTEGER;
    v_price       NUMERIC(12,2);
    v_on_hand     INTEGER;
BEGIN
    v_count := COALESCE(array_length(p_good_ids, 1), 0);

    IF v_count = 0 THEN
        RAISE EXCEPTION 'Список товаров пуст';
    END IF;

    IF v_count IS DISTINCT FROM COALESCE(array_length(p_qtys, 1), 0) THEN
        RAISE EXCEPTION 'Размеры массивов товаров и количеств не совпадают';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM accounts WHERE account_id = p_account_id) THEN
        RAISE EXCEPTION 'Аккаунт % не найден', p_account_id;
    END IF;

    IF p_address_id IS NOT NULL AND NOT EXISTS (
        SELECT 1
        FROM delivery_addresses
        WHERE address_id = p_address_id
          AND account_id = p_account_id
    ) THEN
        RAISE EXCEPTION 'Адрес % не найден у аккаунта %', p_address_id, p_account_id;
    END IF;

    FOR v_i IN 1..v_count LOOP
        v_good_id := p_good_ids[v_i];
        v_qty := p_qtys[v_i];

        IF v_good_id IS NULL OR v_qty IS NULL OR v_qty <= 0 THEN
            RAISE EXCEPTION 'Некорректный товар или количество в позиции %', v_i;
        END IF;

        SELECT g.unit_price INTO v_price
        FROM goods AS g
        WHERE g.good_id = v_good_id
          AND g.available;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Товар % не найден или снят с продажи', v_good_id;
        END IF;

        SELECT sb.on_hand INTO v_on_hand
        FROM stock_balances AS sb
        WHERE sb.good_id = v_good_id
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Для товара % нет складской записи', v_good_id;
        END IF;

        IF v_on_hand < v_qty THEN
            RAISE EXCEPTION 'Недостаточно товара % на складе: доступно %, запрошено %',
                v_good_id, v_on_hand, v_qty;
        END IF;
    END LOOP;

    INSERT INTO purchases (account_id, address_id, state)
    VALUES (p_account_id, p_address_id, 'created')
    RETURNING purchase_id INTO v_purchase_id;

    FOR v_i IN 1..v_count LOOP
        v_good_id := p_good_ids[v_i];
        v_qty := p_qtys[v_i];

        SELECT g.unit_price INTO v_price
        FROM goods AS g
        WHERE g.good_id = v_good_id;

        INSERT INTO purchase_items (purchase_id, good_id, qty, price_at_purchase)
        VALUES (v_purchase_id, v_good_id, v_qty, v_price);

        UPDATE stock_balances
        SET on_hand = on_hand - v_qty,
            last_change = now()
        WHERE good_id = v_good_id;

        v_total := v_total + v_qty * v_price;
    END LOOP;

    INSERT INTO invoices (purchase_id, total, state)
    VALUES (v_purchase_id, v_total, 'waiting');

    RETURN v_purchase_id;
END;
$$;

CREATE OR REPLACE FUNCTION merchant_revenue(
    p_merchant_id BIGINT,
    p_from        DATE,
    p_to          DATE
)
RETURNS NUMERIC
LANGUAGE plpgsql
AS $$
DECLARE
    v_revenue NUMERIC(14,2) := 0;
    v_orders  INTEGER := 0;
BEGIN
    IF p_from IS NULL OR p_to IS NULL OR p_from > p_to THEN
        RAISE EXCEPTION 'Некорректный период: % .. %', p_from, p_to;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM merchants WHERE merchant_id = p_merchant_id) THEN
        RAISE EXCEPTION 'Магазин % не найден', p_merchant_id;
    END IF;

    SELECT
        COALESCE(SUM(pi.qty * pi.price_at_purchase), 0),
        COUNT(DISTINCT p.purchase_id)
    INTO v_revenue, v_orders
    FROM merchants AS m
    INNER JOIN goods          AS g  ON g.merchant_id = m.merchant_id
    INNER JOIN purchase_items AS pi ON pi.good_id = g.good_id
    INNER JOIN purchases      AS p  ON p.purchase_id = pi.purchase_id
    WHERE m.merchant_id = p_merchant_id
      AND p.state IN ('paid', 'sent', 'completed')
      AND p.created_at::date BETWEEN p_from AND p_to;

    RAISE NOTICE 'Магазин %: выручка % руб. (заказов: %)',
        p_merchant_id, v_revenue, v_orders;

    RETURN v_revenue;
END;
$$;

CREATE OR REPLACE FUNCTION fn_log_price_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.unit_price IS DISTINCT FROM OLD.unit_price THEN
        INSERT INTO price_log (good_id, price_before, price_after)
        VALUES (NEW.good_id, OLD.unit_price, NEW.unit_price);
    END IF;
    RETURN NULL;
END;
$$;

CREATE TRIGGER trg_goods_price_audit
AFTER UPDATE OF unit_price ON goods
FOR EACH ROW
EXECUTE FUNCTION fn_log_price_change();

CREATE OR REPLACE FUNCTION fn_recalc_good_rating()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_good_id BIGINT;
BEGIN
    IF TG_OP = 'DELETE' THEN
        v_good_id := OLD.good_id;
    ELSE
        v_good_id := NEW.good_id;
    END IF;

    UPDATE goods
    SET rating = COALESCE(
        (SELECT ROUND(AVG(f.stars), 2) FROM feedback AS f WHERE f.good_id = v_good_id),
        0
    )
    WHERE good_id = v_good_id;

    RETURN NULL;
END;
$$;

CREATE TRIGGER trg_feedback_rating
AFTER INSERT OR UPDATE OF stars OR DELETE ON feedback
FOR EACH ROW
EXECUTE FUNCTION fn_recalc_good_rating();

-- =========================================================
-- 4. Демонстрация транзакций и серверной логики
-- =========================================================
SELECT on_hand AS stock_good1_before
FROM stock_balances WHERE good_id = 1;

BEGIN;

INSERT INTO purchases (account_id, address_id, state)
VALUES (1, 1, 'paid');

INSERT INTO purchase_items (purchase_id, good_id, qty, price_at_purchase)
SELECT
    currval(pg_get_serial_sequence('purchases', 'purchase_id')),
    g.good_id,
    2,
    g.unit_price
FROM goods AS g
WHERE g.good_id = 1;

UPDATE stock_balances
SET on_hand = on_hand - 2,
    last_change = now()
WHERE good_id = 1;

INSERT INTO invoices (purchase_id, total, state, settled_at)
SELECT
    currval(pg_get_serial_sequence('purchases', 'purchase_id')),
    SUM(qty * price_at_purchase),
    'settled',
    now()
FROM purchase_items
WHERE purchase_id = currval(pg_get_serial_sequence('purchases', 'purchase_id'));

COMMIT;

SELECT
    currval(pg_get_serial_sequence('purchases', 'purchase_id')) AS committed_purchase_id,
    (SELECT on_hand FROM stock_balances WHERE good_id = 1) AS stock_good1_after_commit;

SELECT on_hand AS stock_good2_before_rollback
FROM stock_balances WHERE good_id = 2;

BEGIN;

UPDATE stock_balances
SET on_hand = on_hand - 5,
    last_change = now()
WHERE good_id = 2;

DO $$
BEGIN
    BEGIN
        UPDATE goods SET unit_price = -10 WHERE good_id = 3;
    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE 'Ожидаемая ошибка ограничения CHECK: %', SQLERRM;
    END;
END $$;

ROLLBACK;

SELECT on_hand AS stock_good2_after_rollback
FROM stock_balances WHERE good_id = 2;

SELECT create_purchase(
    2,
    2,
    ARRAY[1, 2]::BIGINT[],
    ARRAY[2, 3]::INTEGER[]
) AS created_purchase_id;

SELECT good_id, on_hand AS stock_after_create_purchase
FROM stock_balances
WHERE good_id IN (1, 2)
ORDER BY good_id;

-- Проверка атомарности при нехватке товара во второй позиции
DO $$
DECLARE
    v_before BIGINT;
    v_after  BIGINT;
BEGIN
    SELECT COUNT(*) INTO v_before FROM purchases;

    BEGIN
        PERFORM create_purchase(
            3,
            3,
            ARRAY[1, 2]::BIGINT[],
            ARRAY[1, 999999]::INTEGER[]
        );
    EXCEPTION
        WHEN OTHERS THEN
            RAISE NOTICE 'Ожидаемая ошибка: %', SQLERRM;
    END;

    SELECT COUNT(*) INTO v_after FROM purchases;
    RAISE NOTICE 'Заказов до/после: %/%', v_before, v_after;
END $$;

SELECT merchant_revenue(1, current_date - 150, current_date) AS merchant_1_revenue;

-- Аудит изменения цены товара 3
SELECT good_id, unit_price AS price_before_update
FROM goods WHERE good_id = 3;

UPDATE goods
SET unit_price = unit_price + 1000
WHERE good_id = 3;

UPDATE goods
SET good_name = good_name || ' (акция)'
WHERE good_id = 3;

SELECT log_id, good_id, price_before, price_after, logged_by
FROM price_log
ORDER BY log_id;

-- Пересчёт рейтинга товара 1500 при изменении отзывов
SELECT rating AS rating_before_feedback_demo
FROM goods WHERE good_id = 1500;

INSERT INTO feedback (account_id, good_id, stars, comment)
VALUES (1, 1500, 5, 'Отличный товар');

SELECT 'после 1-го отзыва (5)' AS step, rating
FROM goods WHERE good_id = 1500;

INSERT INTO feedback (account_id, good_id, stars, comment)
VALUES (2, 1500, 3, 'Нормально, но есть замечания');

SELECT 'после 2-го отзыва (5 и 3)' AS step, rating
FROM goods WHERE good_id = 1500;

UPDATE feedback
SET stars = 4, comment = 'Хорошо, оценка повышена'
WHERE account_id = 2 AND good_id = 1500;

SELECT 'после изменения оценки на 4' AS step, rating
FROM goods WHERE good_id = 1500;

DELETE FROM feedback WHERE good_id = 1500;

SELECT 'после удаления отзывов' AS step, rating
FROM goods WHERE good_id = 1500;

-- =========================================================
-- 5. Представления и материализованная витрина
-- =========================================================
CREATE VIEW v_group_stats AS
SELECT
    c.group_id,
    c.group_name,
    c.parent_group_id,
    COUNT(g.good_id)                        AS goods_count,
    ROUND(AVG(g.unit_price), 2)             AS avg_price,
    MIN(g.unit_price)                       AS min_price,
    MAX(g.unit_price)                       AS max_price,
    ROUND(AVG(NULLIF(g.rating, 0)), 2)      AS avg_rating,
    COALESCE(SUM(sb.on_hand), 0)            AS total_on_hand
FROM catalog_groups AS c
LEFT JOIN goods AS g ON g.group_id = c.group_id
LEFT JOIN stock_balances AS sb ON sb.good_id = g.good_id
GROUP BY c.group_id, c.group_name, c.parent_group_id;

CREATE VIEW v_merchant_revenue AS
SELECT
    m.merchant_id,
    m.shop_name,
    COUNT(DISTINCT p.purchase_id) AS completed_orders_count,
    COALESCE(SUM(
        CASE WHEN p.purchase_id IS NOT NULL
             THEN pi.qty * pi.price_at_purchase
             ELSE 0 END
    ), 0) AS completed_revenue,
    COUNT(DISTINCT CASE WHEN p.purchase_id IS NOT NULL
                        THEN g.good_id END) AS goods_in_completed_orders
FROM merchants AS m
LEFT JOIN goods          AS g  ON g.merchant_id = m.merchant_id
LEFT JOIN purchase_items AS pi ON pi.good_id = g.good_id
LEFT JOIN purchases      AS p  ON p.purchase_id = pi.purchase_id
                               AND p.state = 'completed'
GROUP BY m.merchant_id, m.shop_name;

CREATE VIEW v_goods_without_feedback AS
SELECT
    g.good_id,
    g.good_name,
    g.unit_price,
    c.group_name,
    m.shop_name
FROM goods AS g
LEFT JOIN feedback AS f ON f.good_id = g.good_id
INNER JOIN catalog_groups AS c ON c.group_id = g.group_id
INNER JOIN merchants AS m ON m.merchant_id = g.merchant_id
WHERE f.feedback_id IS NULL;

CREATE MATERIALIZED VIEW mv_group_sales AS
SELECT
    c.group_id,
    c.group_name,
    COUNT(DISTINCT g.good_id) AS goods_count,
    COUNT(DISTINCT p.purchase_id) AS orders_count,
    COALESCE(SUM(
        CASE WHEN p.purchase_id IS NOT NULL
             THEN pi.qty * pi.price_at_purchase
             ELSE 0 END
    ), 0) AS revenue
FROM catalog_groups AS c
LEFT JOIN goods AS g ON g.group_id = c.group_id
LEFT JOIN purchase_items AS pi ON pi.good_id = g.good_id
LEFT JOIN purchases AS p ON p.purchase_id = pi.purchase_id
                         AND p.state IN ('paid', 'sent', 'completed')
GROUP BY c.group_id, c.group_name;

CREATE UNIQUE INDEX uq_mv_group_sales_group
    ON mv_group_sales (group_id);

REFRESH MATERIALIZED VIEW CONCURRENTLY mv_group_sales;

-- =========================================================
-- 6. Индексы, планы EXPLAIN и размеры
-- =========================================================
-- Планы до создания индексов
EXPLAIN (ANALYZE, BUFFERS)
SELECT good_id, unit_price
FROM goods
WHERE group_id = 6
  AND unit_price < 5000;

EXPLAIN (ANALYZE, BUFFERS)
SELECT good_id, good_name, specs ->> 'color' AS color
FROM goods
WHERE group_id = 5
  AND specs @> '{"color": "black"}';

CREATE INDEX ix_goods_group_price
    ON goods (group_id, unit_price);

CREATE INDEX ix_goods_specs_gin
    ON goods USING GIN (specs);

CREATE INDEX ix_purchase_items_good
    ON purchase_items (good_id);

CREATE INDEX ix_feedback_good
    ON feedback (good_id);

CREATE INDEX ix_purchases_state_created
    ON purchases (state, created_at);

ANALYZE goods;
ANALYZE purchase_items;
ANALYZE feedback;
ANALYZE purchases;

-- Планы после создания индексов
EXPLAIN (ANALYZE, BUFFERS)
SELECT good_id, unit_price
FROM goods
WHERE group_id = 6
  AND unit_price < 5000;

EXPLAIN (ANALYZE, BUFFERS)
SELECT good_id, good_name, specs ->> 'color' AS color
FROM goods
WHERE group_id = 5
  AND specs @> '{"color": "black"}';

SELECT 'goods (с индексами)' AS object_name, pg_size_pretty(pg_total_relation_size('goods')) AS size
UNION ALL
SELECT 'purchase_items (с индексами)', pg_size_pretty(pg_total_relation_size('purchase_items'))
UNION ALL
SELECT 'feedback (с индексами)', pg_size_pretty(pg_total_relation_size('feedback'))
UNION ALL
SELECT 'ix_goods_group_price', pg_size_pretty(pg_relation_size('ix_goods_group_price'))
UNION ALL
SELECT 'ix_goods_specs_gin', pg_size_pretty(pg_relation_size('ix_goods_specs_gin'))
UNION ALL
SELECT 'ix_purchase_items_good', pg_size_pretty(pg_relation_size('ix_purchase_items_good'))
UNION ALL
SELECT 'ix_feedback_good', pg_size_pretty(pg_relation_size('ix_feedback_good'))
UNION ALL
SELECT 'ix_purchases_state_created', pg_size_pretty(pg_relation_size('ix_purchases_state_created'))
UNION ALL
SELECT 'mv_group_sales', pg_size_pretty(pg_total_relation_size('mv_group_sales'));

-- =========================================================
-- 7. Аналитические запросы (14 групп)
-- =========================================================

-- 7.1. INNER JOIN четырёх таблиц
SELECT
    g.good_id,
    g.good_name,
    g.unit_price,
    c.group_name,
    m.shop_name,
    sb.on_hand
FROM goods AS g
INNER JOIN catalog_groups AS c  ON c.group_id = g.group_id
INNER JOIN merchants      AS m  ON m.merchant_id = g.merchant_id
INNER JOIN stock_balances AS sb ON sb.good_id = g.good_id
WHERE g.available
ORDER BY g.good_id
LIMIT 15;

-- 7.2. LEFT JOIN: товары без отзывов
SELECT COUNT(*) AS goods_without_feedback
FROM goods AS g
LEFT JOIN feedback AS f ON f.good_id = g.good_id
WHERE f.feedback_id IS NULL;

-- 7.3. Агрегация по группам каталога
SELECT
    c.group_id,
    c.group_name,
    COUNT(g.good_id)            AS goods_count,
    ROUND(AVG(g.unit_price), 2) AS avg_price,
    MIN(g.unit_price)           AS min_price,
    MAX(g.unit_price)           AS max_price
FROM catalog_groups AS c
LEFT JOIN goods AS g ON g.group_id = c.group_id
GROUP BY c.group_id, c.group_name
ORDER BY avg_price DESC, c.group_id;

-- 7.4. HAVING: выручка магазина выше 5 000 000 руб.
SELECT
    m.merchant_id,
    m.shop_name,
    COUNT(DISTINCT p.purchase_id)      AS orders_count,
    SUM(pi.qty * pi.price_at_purchase) AS revenue
FROM merchants AS m
INNER JOIN goods          AS g  ON g.merchant_id = m.merchant_id
INNER JOIN purchase_items AS pi ON pi.good_id = g.good_id
INNER JOIN purchases      AS p  ON p.purchase_id = pi.purchase_id
                               AND p.state IN ('paid', 'sent', 'completed')
GROUP BY m.merchant_id, m.shop_name
HAVING SUM(pi.qty * pi.price_at_purchase) > 5000000
ORDER BY revenue DESC;

-- 7.5. Скалярный подзапрос: товары дороже средней цены
SELECT
    g.good_id,
    g.good_name,
    g.unit_price,
    (SELECT ROUND(AVG(g2.unit_price), 2) FROM goods AS g2) AS avg_catalog_price
FROM goods AS g
WHERE g.unit_price > (SELECT AVG(g2.unit_price) FROM goods AS g2)
ORDER BY g.unit_price DESC, g.good_id
LIMIT 15;

-- 7.6. Подзапрос с IN
SELECT m.merchant_id, m.shop_name
FROM merchants AS m
WHERE m.merchant_id IN (
    SELECT g.merchant_id
    FROM goods AS g
    WHERE g.group_id IN (
        SELECT c.group_id
        FROM catalog_groups AS c
        WHERE c.group_name IN ('Смартфоны', 'Кухня', 'Настольные игры')
    )
)
ORDER BY m.merchant_id;

-- 7.7. Коррелированный EXISTS
SELECT c.group_id, c.group_name
FROM catalog_groups AS c
WHERE EXISTS (
    SELECT 1
    FROM goods AS g
    WHERE g.group_id = c.group_id
      AND g.unit_price < 6000
)
ORDER BY c.group_id;

-- 7.8. Рекурсивный CTE: дерево групп
WITH RECURSIVE group_tree AS (
    SELECT
        group_id,
        parent_group_id,
        group_name,
        1::INTEGER       AS level,
        group_name::TEXT AS full_path
    FROM catalog_groups
    WHERE parent_group_id IS NULL

    UNION ALL

    SELECT
        child.group_id,
        child.parent_group_id,
        child.group_name,
        parent.level + 1,
        parent.full_path || ' / ' || child.group_name
    FROM catalog_groups AS child
    INNER JOIN group_tree AS parent ON parent.group_id = child.parent_group_id
)
SELECT
    group_id,
    level,
    repeat('    ', level - 1) || group_name AS tree_view,
    full_path,
    (SELECT COUNT(*) FROM goods AS g WHERE g.group_id = group_tree.group_id) AS goods_count
FROM group_tree
ORDER BY full_path;

-- 7.9. ROW_NUMBER, RANK, DENSE_RANK
WITH demo(value) AS (
    VALUES (250), (250), (180), (180), (90)
)
SELECT
    value,
    ROW_NUMBER() OVER (ORDER BY value DESC) AS row_number,
    RANK()       OVER (ORDER BY value DESC) AS rank,
    DENSE_RANK() OVER (ORDER BY value DESC) AS dense_rank
FROM demo
ORDER BY value DESC;

SELECT
    c.group_name,
    g.good_name,
    g.unit_price,
    ROW_NUMBER() OVER w AS row_number,
    RANK()       OVER w AS rank,
    DENSE_RANK() OVER w AS dense_rank
FROM goods AS g
INNER JOIN catalog_groups AS c ON c.group_id = g.group_id
WHERE g.group_id = 5
WINDOW w AS (PARTITION BY g.group_id ORDER BY g.unit_price DESC, g.good_id)
ORDER BY g.unit_price DESC, g.good_id
LIMIT 10;

-- 7.10. Три самых дорогих товара в каждой группе
WITH ranked_goods AS (
    SELECT
        c.group_name,
        g.good_id,
        g.good_name,
        g.unit_price,
        ROW_NUMBER() OVER (
            PARTITION BY g.group_id
            ORDER BY g.unit_price DESC, g.good_id
        ) AS price_rank
    FROM goods AS g
    INNER JOIN catalog_groups AS c ON c.group_id = g.group_id
)
SELECT group_name, price_rank, good_id, good_name, unit_price
FROM ranked_goods
WHERE price_rank <= 3
ORDER BY group_name, price_rank;

-- 7.11. Нарастающий итог, LAG и LEAD
WITH daily_revenue AS (
    SELECT
        p.created_at::date                 AS day,
        SUM(pi.qty * pi.price_at_purchase) AS day_revenue
    FROM purchases AS p
    INNER JOIN purchase_items AS pi ON pi.purchase_id = p.purchase_id
    WHERE p.state IN ('paid', 'sent', 'completed')
    GROUP BY p.created_at::date
)
SELECT
    day,
    day_revenue,
    SUM(day_revenue) OVER (
        ORDER BY day
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS running_total
FROM daily_revenue
ORDER BY day
LIMIT 15;

WITH daily_revenue AS (
    SELECT
        p.created_at::date                 AS day,
        SUM(pi.qty * pi.price_at_purchase) AS day_revenue
    FROM purchases AS p
    INNER JOIN purchase_items AS pi ON pi.purchase_id = p.purchase_id
    WHERE p.state IN ('paid', 'sent', 'completed')
    GROUP BY p.created_at::date
)
SELECT
    day,
    day_revenue,
    LAG(day_revenue)  OVER (ORDER BY day) AS prev_day_revenue,
    LEAD(day_revenue) OVER (ORDER BY day) AS next_day_revenue,
    day_revenue - LAG(day_revenue) OVER (ORDER BY day) AS growth_abs,
    ROUND(
        100.0 * (day_revenue - LAG(day_revenue) OVER (ORDER BY day))
        / NULLIF(LAG(day_revenue) OVER (ORDER BY day), 0),
        2
    ) AS growth_pct
FROM daily_revenue
ORDER BY day
LIMIT 15;

-- 7.12. Доля магазина в выручке группы (пример для «Смартфонов»)
WITH merchant_group_revenue AS (
    SELECT
        c.group_id,
        c.group_name,
        m.merchant_id,
        m.shop_name,
        SUM(pi.qty * pi.price_at_purchase) AS revenue
    FROM merchants AS m
    INNER JOIN goods          AS g  ON g.merchant_id = m.merchant_id
    INNER JOIN catalog_groups AS c  ON c.group_id = g.group_id
    INNER JOIN purchase_items AS pi ON pi.good_id = g.good_id
    INNER JOIN purchases      AS p  ON p.purchase_id = pi.purchase_id
                                   AND p.state IN ('paid', 'sent', 'completed')
    GROUP BY c.group_id, c.group_name, m.merchant_id, m.shop_name
)
SELECT
    group_name,
    shop_name,
    revenue,
    SUM(revenue) OVER (PARTITION BY group_id) AS group_revenue,
    ROUND(100.0 * revenue / SUM(revenue) OVER (PARTITION BY group_id), 2) AS share_pct
FROM merchant_group_revenue
WHERE group_name = 'Смартфоны'
ORDER BY revenue DESC, shop_name;

-- 7.13. JSONB: извлечение полей, вложенный путь и фильтрация
SELECT
    good_id,
    good_name,
    specs ->> 'brand'                 AS brand,
    specs ->> 'color'                 AS color,
    specs #>> '{size,width_mm}'       AS width_mm,
    (specs ->> 'storage_gb')::INTEGER AS storage_gb
FROM goods
WHERE group_id = 5
ORDER BY good_id
LIMIT 10;

SELECT
    good_id,
    good_name,
    specs ->> 'color' AS color
FROM goods
WHERE group_id = 5
  AND specs @> '{"color": "black"}'
ORDER BY good_id
LIMIT 15;

SELECT COUNT(*) AS goods_with_author
FROM goods
WHERE specs ? 'author';

-- 7.14. Обращение к представлениям и материализованной витрине
SELECT group_id, group_name, goods_count, avg_price, avg_rating, total_on_hand
FROM v_group_stats
ORDER BY avg_price DESC, group_id;

SELECT merchant_id, shop_name, completed_orders_count,
       completed_revenue, goods_in_completed_orders
FROM v_merchant_revenue
ORDER BY completed_revenue DESC, merchant_id
LIMIT 5;

SELECT COUNT(*) AS goods_without_feedback_view
FROM v_goods_without_feedback;

SELECT group_id, group_name, goods_count, orders_count, revenue
FROM mv_group_sales
ORDER BY revenue DESC
LIMIT 5;

REFRESH MATERIALIZED VIEW CONCURRENTLY mv_group_sales;

-- =========================================================
-- 8. Контроль целостности и итоговые показатели
-- =========================================================
SELECT COUNT(*) AS rating_mismatches
FROM goods AS g
WHERE g.rating IS DISTINCT FROM COALESCE(
    (SELECT ROUND(AVG(f.stars), 2) FROM feedback AS f WHERE f.good_id = g.good_id),
    0
);

SELECT COUNT(*) AS invoice_total_mismatches
FROM invoices AS i
INNER JOIN (
    SELECT purchase_id, SUM(qty * price_at_purchase) AS total
    FROM purchase_items
    GROUP BY purchase_id
) AS t ON t.purchase_id = i.purchase_id
WHERE i.total <> t.total;

SELECT COUNT(*) AS negative_stock_rows
FROM stock_balances
WHERE on_hand < 0;

SELECT constraint_type, COUNT(*) AS constraints_count
FROM information_schema.table_constraints
WHERE table_schema = 'public'
  AND constraint_name ~ '^(pk_|fk_|uq_|ck_)'
GROUP BY constraint_type
ORDER BY constraint_type;

SELECT 'accounts' AS table_name, COUNT(*) AS records FROM accounts
UNION ALL SELECT 'merchants', COUNT(*) FROM merchants
UNION ALL SELECT 'catalog_groups', COUNT(*) FROM catalog_groups
UNION ALL SELECT 'goods', COUNT(*) FROM goods
UNION ALL SELECT 'stock_balances', COUNT(*) FROM stock_balances
UNION ALL SELECT 'baskets', COUNT(*) FROM baskets
UNION ALL SELECT 'basket_items', COUNT(*) FROM basket_items
UNION ALL SELECT 'delivery_addresses', COUNT(*) FROM delivery_addresses
UNION ALL SELECT 'purchases', COUNT(*) FROM purchases
UNION ALL SELECT 'purchase_items', COUNT(*) FROM purchase_items
UNION ALL SELECT 'invoices', COUNT(*) FROM invoices
UNION ALL SELECT 'feedback', COUNT(*) FROM feedback
UNION ALL SELECT 'shipments', COUNT(*) FROM shipments
UNION ALL SELECT 'price_log', COUNT(*) FROM price_log
ORDER BY records DESC, table_name;

-- =========================================================
-- Лабораторная работа №5
-- Транзакции, PL/pgSQL, функции и триггеры (вариант 2)
-- =========================================================

-- ---------------------------------------------------------
-- 0. Подготовка схемы: рейтинг товара и журнал цен
-- ---------------------------------------------------------
ALTER TABLE goods
    ADD COLUMN IF NOT EXISTS rating NUMERIC(3,2) NOT NULL DEFAULT 0;

ALTER TABLE goods DROP CONSTRAINT IF EXISTS ck_goods_rating;
ALTER TABLE goods
    ADD CONSTRAINT ck_goods_rating CHECK (rating BETWEEN 0 AND 5);

CREATE TABLE IF NOT EXISTS price_log (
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

TRUNCATE TABLE price_log RESTART IDENTITY;

-- Первичный пересчёт рейтинга по уже загруженным отзывам
UPDATE goods AS g
SET rating = COALESCE(
    (SELECT ROUND(AVG(f.stars), 2) FROM feedback AS f WHERE f.good_id = g.good_id),
    0
);

-- ---------------------------------------------------------
-- 1. Транзакция с COMMIT
--    Оформляем заказ 1201: заказ, позиция, списание остатка, счёт.
-- ---------------------------------------------------------
SELECT on_hand AS stock_good1_before
FROM stock_balances
WHERE good_id = 1;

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

-- ---------------------------------------------------------
-- 2. Транзакция с ошибкой и ROLLBACK
--    Списываем 5 единиц товара 2, затем получаем ошибку CHECK
--    при попытке установить цену товара 3 равной -10.
-- ---------------------------------------------------------
SELECT on_hand AS stock_good2_before_rollback
FROM stock_balances
WHERE good_id = 2;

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
FROM stock_balances
WHERE good_id = 2;

-- ---------------------------------------------------------
-- 3. Функция атомарного оформления заказа
-- ---------------------------------------------------------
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

    -- Предварительная проверка товаров, количеств и остатков.
    -- Строки склада блокируются до изменения.
    FOR v_i IN 1..v_count LOOP
        v_good_id := p_good_ids[v_i];
        v_qty := p_qtys[v_i];

        IF v_good_id IS NULL OR v_qty IS NULL OR v_qty <= 0 THEN
            RAISE EXCEPTION 'Некорректный товар или количество в позиции %', v_i;
        END IF;

        SELECT g.unit_price
        INTO v_price
        FROM goods AS g
        WHERE g.good_id = v_good_id
          AND g.available;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Товар % не найден или снят с продажи', v_good_id;
        END IF;

        SELECT sb.on_hand
        INTO v_on_hand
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

-- Успешное оформление заказа 1202: товар 1 — 2 шт., товар 2 — 3 шт.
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

SELECT purchase_id, good_id, qty, price_at_purchase
FROM purchase_items
WHERE purchase_id = currval(pg_get_serial_sequence('purchases', 'purchase_id'))
ORDER BY good_id;

-- Проверка атомарности: первая позиция корректна, вторая — нехватка остатка.
-- Заказ не должен сохраниться, остаток товара 1 не должен измениться.
DO $$
DECLARE
    v_purchases_before BIGINT;
    v_purchases_after  BIGINT;
    v_stock_before     INTEGER;
    v_stock_after      INTEGER;
BEGIN
    SELECT COUNT(*) INTO v_purchases_before FROM purchases;
    SELECT on_hand INTO v_stock_before FROM stock_balances WHERE good_id = 1;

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

    SELECT COUNT(*) INTO v_purchases_after FROM purchases;
    SELECT on_hand INTO v_stock_after FROM stock_balances WHERE good_id = 1;

    RAISE NOTICE 'Заказов до/после: %/%, остаток товара 1 до/после: %/%',
        v_purchases_before, v_purchases_after, v_stock_before, v_stock_after;
END $$;

-- ---------------------------------------------------------
-- 4. Функция расчёта выручки магазина за период
-- ---------------------------------------------------------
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

SELECT merchant_revenue(1, current_date - 150, current_date) AS merchant_1_revenue;

-- ---------------------------------------------------------
-- 5. Триггер аудита изменения цены товара
-- ---------------------------------------------------------
DROP TRIGGER IF EXISTS trg_goods_price_audit ON goods;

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

SELECT good_id, unit_price AS price_before_update
FROM goods
WHERE good_id = 3;

UPDATE goods
SET unit_price = unit_price + 1000
WHERE good_id = 3;

-- Изменение названия не должно создавать запись в журнале цен
UPDATE goods
SET good_name = good_name || ' (акция)'
WHERE good_id = 3;

SELECT log_id, good_id, price_before, price_after, logged_by
FROM price_log
ORDER BY log_id;

-- ---------------------------------------------------------
-- 6. Триггер автоматического пересчёта рейтинга товара
-- ---------------------------------------------------------
DROP TRIGGER IF EXISTS trg_feedback_rating ON feedback;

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

SELECT rating AS rating_before_feedback_demo
FROM goods
WHERE good_id = 1500;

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
WHERE account_id = 2
  AND good_id = 1500;

SELECT 'после изменения оценки на 4' AS step, rating
FROM goods WHERE good_id = 1500;

DELETE FROM feedback
WHERE good_id = 1500;

SELECT 'после удаления отзывов' AS step, rating
FROM goods WHERE good_id = 1500;

-- ---------------------------------------------------------
-- 7. Контроль согласованности рейтинга
-- ---------------------------------------------------------
SELECT COUNT(*) AS rating_mismatches
FROM goods AS g
WHERE g.rating IS DISTINCT FROM COALESCE(
    (SELECT ROUND(AVG(f.stars), 2) FROM feedback AS f WHERE f.good_id = g.good_id),
    0
);

SELECT
    (SELECT COUNT(*) FROM purchases)      AS purchases_total,
    (SELECT COUNT(*) FROM purchase_items) AS purchase_items_total,
    (SELECT COUNT(*) FROM invoices)       AS invoices_total,
    (SELECT COUNT(*) FROM price_log)      AS price_log_rows;

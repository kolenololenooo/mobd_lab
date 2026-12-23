-- =========================================================
-- Лабораторная работа №6
-- JSONB, индексы, EXPLAIN ANALYZE и стоимость записи (вариант 2)
-- =========================================================

SET jit = off;

-- ---------------------------------------------------------
-- 0. Подготовка: удаляем индексы, чтобы каждый запуск начинался
--    с состояния «до оптимизации»
-- ---------------------------------------------------------
DROP INDEX IF EXISTS ix_goods_specs_gin;
DROP INDEX IF EXISTS ix_feedback_good;
DROP INDEX IF EXISTS ix_purchase_items_good;
DROP INDEX IF EXISTS ix_goods_group_price;

ALTER TABLE goods
    ADD COLUMN IF NOT EXISTS specs JSONB;

-- Заполняем характеристики, различающиеся по группам каталога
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

-- ---------------------------------------------------------
-- 1-2. Запросы к JSONB
-- ---------------------------------------------------------

-- 2.1. Извлечение полей: ->> возвращает текст, -> — JSONB
SELECT
    good_id,
    good_name,
    specs ->> 'brand'                    AS brand,
    specs -> 'screen_in'                 AS screen_in_json,
    (specs ->> 'storage_gb')::INTEGER    AS storage_gb,
    specs ->> 'color'                    AS color
FROM goods
WHERE group_id = 5
ORDER BY good_id
LIMIT 10;

-- 2.2. Вложенный путь: #>> и #>
SELECT
    good_id,
    good_name,
    specs #>> '{size,width_mm}'  AS width_mm,
    specs #>> '{size,height_mm}' AS height_mm
FROM goods
WHERE group_id = 5
ORDER BY good_id
LIMIT 10;

-- 2.3. Фильтрация оператором @>: товары группы 5 чёрного цвета
SELECT
    good_id,
    good_name,
    specs ->> 'brand' AS brand,
    specs ->> 'color' AS color
FROM goods
WHERE group_id = 5
  AND specs @> '{"color": "black"}'
ORDER BY good_id
LIMIT 15;

-- 2.4. Проверка наличия ключа верхнего уровня оператором ?
SELECT COUNT(*) AS goods_with_author
FROM goods
WHERE specs ? 'author';

-- 2.5. Вложенный фрагмент JSONB
SELECT
    good_id,
    good_name,
    specs #>> '{size,width_mm}' AS width_mm
FROM goods
WHERE group_id = 5
  AND specs @> '{"size": {"width_mm": 85}}'
ORDER BY good_id;

-- ---------------------------------------------------------
-- 3. Планы запросов ДО создания индексов
-- ---------------------------------------------------------
SELECT COUNT(*) AS goods_rows FROM goods;
SELECT COUNT(*) AS purchase_items_rows FROM purchase_items;
SELECT COUNT(*) AS feedback_rows FROM feedback;

-- Q1: группа 6 и цена ниже 5000
EXPLAIN (ANALYZE, BUFFERS)
SELECT good_id, good_name, unit_price
FROM goods
WHERE group_id = 6
  AND unit_price < 5000;

-- Q2: позиции заказов для товара 78
EXPLAIN (ANALYZE, BUFFERS)
SELECT purchase_id, good_id, qty, price_at_purchase
FROM purchase_items
WHERE good_id = 78;

-- Q3: отзывы на товар 250
EXPLAIN (ANALYZE, BUFFERS)
SELECT feedback_id, account_id, stars
FROM feedback
WHERE good_id = 250;

-- Q4: чёрные смартфоны (JSONB + фильтр по группе)
EXPLAIN (ANALYZE, BUFFERS)
SELECT good_id, good_name, specs ->> 'color' AS color
FROM goods
WHERE group_id = 5
  AND specs @> '{"color": "black"}';

-- ---------------------------------------------------------
-- 4-5. Создание индексов
-- ---------------------------------------------------------
CREATE INDEX ix_goods_group_price
    ON goods (group_id, unit_price);

CREATE INDEX ix_purchase_items_good
    ON purchase_items (good_id);

CREATE INDEX ix_feedback_good
    ON feedback (good_id);

CREATE INDEX ix_goods_specs_gin
    ON goods USING GIN (specs);

ANALYZE goods;
ANALYZE purchase_items;
ANALYZE feedback;

-- ---------------------------------------------------------
-- 6. Планы запросов ПОСЛЕ создания индексов
-- ---------------------------------------------------------
EXPLAIN (ANALYZE, BUFFERS)
SELECT good_id, good_name, unit_price
FROM goods
WHERE group_id = 6
  AND unit_price < 5000;

EXPLAIN (ANALYZE, BUFFERS)
SELECT purchase_id, good_id, qty, price_at_purchase
FROM purchase_items
WHERE good_id = 78;

EXPLAIN (ANALYZE, BUFFERS)
SELECT feedback_id, account_id, stars
FROM feedback
WHERE good_id = 250;

EXPLAIN (ANALYZE, BUFFERS)
SELECT good_id, good_name, specs ->> 'color' AS color
FROM goods
WHERE group_id = 5
  AND specs @> '{"color": "black"}';

-- ---------------------------------------------------------
-- 7. Размеры таблиц и индексов
-- ---------------------------------------------------------
SELECT 'goods (с индексами)'              AS object_name, pg_size_pretty(pg_total_relation_size('goods')) AS size
UNION ALL
SELECT 'purchase_items (с индексами)', pg_size_pretty(pg_total_relation_size('purchase_items'))
UNION ALL
SELECT 'feedback (с индексами)', pg_size_pretty(pg_total_relation_size('feedback'))
UNION ALL
SELECT 'ix_goods_group_price', pg_size_pretty(pg_relation_size('ix_goods_group_price'))
UNION ALL
SELECT 'ix_purchase_items_good', pg_size_pretty(pg_relation_size('ix_purchase_items_good'))
UNION ALL
SELECT 'ix_feedback_good', pg_size_pretty(pg_relation_size('ix_feedback_good'))
UNION ALL
SELECT 'ix_goods_specs_gin', pg_size_pretty(pg_relation_size('ix_goods_specs_gin'));

-- ---------------------------------------------------------
-- 8. Бенчмарк вставки 40 000 строк:
--    таблица без индексов и таблица с двумя индексами
-- ---------------------------------------------------------
DROP TABLE IF EXISTS bench_plain;
DROP TABLE IF EXISTS bench_indexed;

CREATE TABLE bench_plain (
    id        BIGINT,
    category  INTEGER,
    price     NUMERIC(12,2),
    label     TEXT
);

CREATE TABLE bench_indexed (
    id        BIGINT,
    category  INTEGER,
    price     NUMERIC(12,2),
    label     TEXT
);

CREATE INDEX ix_bench_indexed_category ON bench_indexed (category);
CREATE INDEX ix_bench_indexed_price    ON bench_indexed (price);

DO $$
DECLARE
    t0             TIMESTAMPTZ;
    t1             TIMESTAMPTZ;
    v_no_idx_ms    NUMERIC;
    v_with_idx_ms  NUMERIC;
    v_rows         INTEGER := 40000;
BEGIN
    TRUNCATE bench_plain;
    t0 := clock_timestamp();
    INSERT INTO bench_plain (id, category, price, label)
    SELECT
        g,
        (g % 12) + 1,
        ROUND((1500 + random() * 28500)::numeric, 2),
        'Метка ' || g
    FROM generate_series(1, v_rows) AS g;
    t1 := clock_timestamp();
    v_no_idx_ms := ROUND(EXTRACT(EPOCH FROM (t1 - t0)) * 1000, 2);

    TRUNCATE bench_indexed;
    t0 := clock_timestamp();
    INSERT INTO bench_indexed (id, category, price, label)
    SELECT
        g,
        (g % 12) + 1,
        ROUND((1500 + random() * 28500)::numeric, 2),
        'Метка ' || g
    FROM generate_series(1, v_rows) AS g;
    t1 := clock_timestamp();
    v_with_idx_ms := ROUND(EXTRACT(EPOCH FROM (t1 - t0)) * 1000, 2);

    RAISE NOTICE 'Вставка % строк: без индексов — % мс, с двумя индексами — % мс, замедление — x%',
        v_rows, v_no_idx_ms, v_with_idx_ms,
        ROUND(v_with_idx_ms / NULLIF(v_no_idx_ms, 0), 2);
END $$;

SELECT
    (SELECT COUNT(*) FROM bench_plain)   AS bench_plain_rows,
    (SELECT COUNT(*) FROM bench_indexed) AS bench_indexed_rows;

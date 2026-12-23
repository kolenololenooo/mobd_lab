-- =========================================================
-- Лабораторная работа №4
-- Оконные функции и аналитика маркетплейса (вариант 2)
-- =========================================================

-- ---------------------------------------------------------
-- 0. Подготовка данных для содержательной аналитики
-- ---------------------------------------------------------

-- Распределяем 1200 заказов по последним 150 дням:
-- по 8 заказов в сутки, время заказа — 0..8 часов.
UPDATE purchases
SET created_at =
        date_trunc('day', now())
      - ((purchase_id % 150) || ' days')::interval
      + ((purchase_id % 9) || ' hours')::interval;

-- Время оплаты счёта — на 3 часа позже создания заказа.
UPDATE invoices AS i
SET settled_at = p.created_at + interval '3 hours'
FROM purchases AS p
WHERE p.purchase_id = i.purchase_id
  AND i.state = 'settled';

-- В исходном наполнении группа товара совпадала с магазином.
-- Переназначаем группы циклическим сдвигом: в каждом блоке из 12
-- товаров все 12 магазинов попадают в разные группы. В итоге в
-- каждой группе 125 товаров и присутствуют все 12 магазинов.
UPDATE goods
SET group_id =
    ((((good_id - 1) / 12) + ((good_id - 1) % 12)) % 12) + 1;

-- Контроль подготовленных данных
SELECT
    COUNT(*)                         AS purchases_total,
    COUNT(DISTINCT created_at::date) AS distinct_days,
    MIN(created_at)::date            AS first_day,
    MAX(created_at)::date            AS last_day
FROM purchases;

SELECT
    COUNT(*)                                     AS groups_total,
    MIN(goods_count)                             AS min_goods_in_group,
    MAX(goods_count)                             AS max_goods_in_group,
    COUNT(*) FILTER (WHERE merchants_count = 12) AS groups_with_all_merchants
FROM (
    SELECT
        group_id,
        COUNT(*)                    AS goods_count,
        COUNT(DISTINCT merchant_id) AS merchants_count
    FROM goods
    GROUP BY group_id
) AS group_sizes;

-- ---------------------------------------------------------
-- 1. ROW_NUMBER, RANK и DENSE_RANK
-- ---------------------------------------------------------

-- 1.1. Различие функций на строках с равными значениями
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

-- 1.2. Рейтинг товаров внутри группы «Смартфоны» (group_id = 5)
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
LIMIT 20;

-- ---------------------------------------------------------
-- 2. Три самых дорогих товара в каждой группе (через CTE)
-- ---------------------------------------------------------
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

-- ---------------------------------------------------------
-- 3. Нарастающий итог выручки по дням
--    Статусы заказов: paid, sent, completed.
-- ---------------------------------------------------------
WITH daily_revenue AS (
    SELECT
        p.created_at::date                  AS day,
        SUM(pi.qty * pi.price_at_purchase)  AS day_revenue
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
LIMIT 30;

-- ---------------------------------------------------------
-- 4. Доля магазина в выручке его группы
-- ---------------------------------------------------------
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
    ROUND(
        100.0 * revenue / SUM(revenue) OVER (PARTITION BY group_id),
        2
    ) AS share_pct
FROM merchant_group_revenue
ORDER BY group_name, revenue DESC, shop_name;

-- ---------------------------------------------------------
-- 5. LAG и LEAD: сравнение выручки с соседними днями
-- ---------------------------------------------------------
WITH daily_revenue AS (
    SELECT
        p.created_at::date                  AS day,
        SUM(pi.qty * pi.price_at_purchase)  AS day_revenue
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
LIMIT 30;

-- ---------------------------------------------------------
-- 6. Одна задача двумя способами:
--    товары с ценой выше средней цены своей группы
-- ---------------------------------------------------------

-- 6.1. Оконная функция AVG() OVER (PARTITION BY ...)
SELECT *
FROM (
    SELECT
        c.group_name,
        g.good_name,
        g.unit_price,
        ROUND(AVG(g.unit_price) OVER (PARTITION BY g.group_id), 2) AS avg_group_price,
        ROUND(g.unit_price - AVG(g.unit_price) OVER (PARTITION BY g.group_id), 2) AS price_diff
    FROM goods AS g
    INNER JOIN catalog_groups AS c ON c.group_id = g.group_id
) AS t
WHERE unit_price > avg_group_price
ORDER BY group_name, unit_price DESC, good_name
LIMIT 20;

-- 6.2. GROUP BY + соединение с агрегирующим подзапросом
SELECT
    c.group_name,
    g.good_name,
    g.unit_price,
    ROUND(avg_g.avg_price, 2) AS avg_group_price,
    ROUND(g.unit_price - avg_g.avg_price, 2) AS price_diff
FROM goods AS g
INNER JOIN catalog_groups AS c ON c.group_id = g.group_id
INNER JOIN (
    SELECT group_id, AVG(unit_price) AS avg_price
    FROM goods
    GROUP BY group_id
) AS avg_g ON avg_g.group_id = g.group_id
WHERE g.unit_price > avg_g.avg_price
ORDER BY c.group_name, g.unit_price DESC, g.good_name
LIMIT 20;

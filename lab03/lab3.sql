-- =========================================================
-- Лабораторная работа №3
-- Соединения, агрегация, подзапросы, CTE и представления
-- Вариант 2: маркетплейс marketplace_v2
-- =========================================================

-- ---------------------------------------------------------
-- 1. INNER JOIN четырёх таблиц:
--    товар — группа каталога — магазин — складской остаток
-- ---------------------------------------------------------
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

-- ---------------------------------------------------------
-- 2. LEFT JOIN: товары, на которые ещё нет отзывов
-- ---------------------------------------------------------
SELECT
    g.good_id,
    g.good_name,
    g.unit_price,
    f.feedback_count,
    f.avg_stars
FROM goods AS g
LEFT JOIN (
    SELECT
        good_id,
        COUNT(*)               AS feedback_count,
        ROUND(AVG(stars), 2)   AS avg_stars
    FROM feedback
    GROUP BY good_id
) AS f ON f.good_id = g.good_id
WHERE f.good_id IS NULL
ORDER BY g.good_id
LIMIT 15;

SELECT COUNT(*) AS goods_without_feedback
FROM goods AS g
LEFT JOIN feedback AS f ON f.good_id = g.good_id
WHERE f.feedback_id IS NULL;

-- ---------------------------------------------------------
-- 3. GROUP BY и агрегаты по группам каталога
-- ---------------------------------------------------------
SELECT
    c.group_id,
    c.group_name,
    COUNT(g.good_id)             AS goods_count,
    ROUND(AVG(g.unit_price), 2)  AS avg_price,
    MIN(g.unit_price)            AS min_price,
    MAX(g.unit_price)            AS max_price
FROM catalog_groups AS c
LEFT JOIN goods AS g ON g.group_id = c.group_id
GROUP BY c.group_id, c.group_name
ORDER BY avg_price DESC, c.group_id;

-- ---------------------------------------------------------
-- 4. HAVING: магазины с выручкой выше 5 000 000 руб.
--    Учитываются только заказы в статусах paid, sent, completed.
-- ---------------------------------------------------------
SELECT
    m.merchant_id,
    m.shop_name,
    COUNT(DISTINCT p.purchase_id)              AS orders_count,
    SUM(pi.qty * pi.price_at_purchase)         AS revenue
FROM merchants AS m
INNER JOIN goods          AS g  ON g.merchant_id = m.merchant_id
INNER JOIN purchase_items AS pi ON pi.good_id = g.good_id
INNER JOIN purchases      AS p  ON p.purchase_id = pi.purchase_id
                               AND p.state IN ('paid', 'sent', 'completed')
GROUP BY m.merchant_id, m.shop_name
HAVING SUM(pi.qty * pi.price_at_purchase) > 5000000
ORDER BY revenue DESC;

-- ---------------------------------------------------------
-- 5. Подзапросы трёх видов
-- ---------------------------------------------------------

-- 5.1. Скалярный подзапрос: товары дороже средней цены каталога
SELECT
    g.good_id,
    g.good_name,
    g.unit_price,
    (SELECT ROUND(AVG(g2.unit_price), 2) FROM goods AS g2) AS avg_catalog_price
FROM goods AS g
WHERE g.unit_price > (SELECT AVG(g2.unit_price) FROM goods AS g2)
ORDER BY g.unit_price DESC, g.good_id
LIMIT 15;

-- 5.2. Подзапрос с IN: магазины, имеющие товары в заданных группах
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

-- 5.3. Коррелированный EXISTS: группы, где есть товар дешевле 6 000 руб.
SELECT c.group_id, c.group_name
FROM catalog_groups AS c
WHERE EXISTS (
    SELECT 1
    FROM goods AS g
    WHERE g.group_id = c.group_id
      AND g.unit_price < 6000
)
ORDER BY c.group_id;

-- 5.4. Коррелированный NOT EXISTS: аккаунты без единого отзыва
SELECT a.account_id, a.login, a.given_name, a.family_name
FROM accounts AS a
WHERE NOT EXISTS (
    SELECT 1 FROM feedback AS f WHERE f.account_id = a.account_id
)
ORDER BY a.account_id
LIMIT 15;

-- ---------------------------------------------------------
-- 6. Общие табличные выражения (CTE)
-- ---------------------------------------------------------

-- 6.1. Обычный CTE: выручка магазинов и средняя оценка их товаров
WITH merchant_revenue AS (
    SELECT
        g.merchant_id,
        SUM(pi.qty * pi.price_at_purchase) AS revenue,
        COUNT(*)                           AS sold_positions
    FROM purchase_items AS pi
    INNER JOIN goods AS g ON g.good_id = pi.good_id
    INNER JOIN purchases AS p ON p.purchase_id = pi.purchase_id
                             AND p.state IN ('paid', 'sent', 'completed')
    GROUP BY g.merchant_id
),
merchant_feedback AS (
    SELECT
        g.merchant_id,
        ROUND(AVG(f.stars), 2) AS avg_stars,
        COUNT(f.feedback_id)   AS feedback_count
    FROM feedback AS f
    INNER JOIN goods AS g ON g.good_id = f.good_id
    GROUP BY g.merchant_id
)
SELECT
    m.merchant_id,
    m.shop_name,
    mr.revenue,
    mr.sold_positions,
    COALESCE(mf.avg_stars, 0)      AS avg_stars,
    COALESCE(mf.feedback_count, 0) AS feedback_count
FROM merchant_revenue AS mr
INNER JOIN merchants AS m ON m.merchant_id = mr.merchant_id
LEFT JOIN merchant_feedback AS mf ON mf.merchant_id = m.merchant_id
ORDER BY mr.revenue DESC, m.merchant_id
LIMIT 5;

-- 6.2. Рекурсивный CTE: дерево групп каталога
WITH RECURSIVE group_tree AS (
    SELECT
        group_id,
        parent_group_id,
        group_name,
        1::INTEGER                       AS level,
        group_name::TEXT                 AS full_path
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

-- ---------------------------------------------------------
-- 7. Представления
-- ---------------------------------------------------------
DROP VIEW IF EXISTS v_merchant_revenue CASCADE;
DROP VIEW IF EXISTS v_goods_without_feedback CASCADE;
DROP VIEW IF EXISTS v_group_stats CASCADE;

-- 7.1. Статистика по группам каталога
CREATE VIEW v_group_stats AS
SELECT
    c.group_id,
    c.group_name,
    c.parent_group_id,
    COUNT(g.good_id)                        AS goods_count,
    ROUND(AVG(g.unit_price), 2)             AS avg_price,
    MIN(g.unit_price)                       AS min_price,
    MAX(g.unit_price)                       AS max_price,
    COALESCE(SUM(sb.on_hand), 0)            AS total_on_hand
FROM catalog_groups AS c
LEFT JOIN goods AS g ON g.group_id = c.group_id
LEFT JOIN stock_balances AS sb ON sb.good_id = g.good_id
GROUP BY c.group_id, c.group_name, c.parent_group_id;

-- 7.2. Выручка магазина только по выполненным (completed) заказам.
--      CASE WHEN p.purchase_id IS NOT NULL нужен потому, что условие
--      state = 'completed' находится в ON у LEFT JOIN.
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

-- 7.3. Товары без отзывов с названием группы и магазина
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

-- ---------------------------------------------------------
-- Контроль: представление v_merchant_revenue совпадает с прямым расчётом
-- ---------------------------------------------------------
WITH direct_revenue AS (
    SELECT
        m.merchant_id,
        COALESCE(SUM(
            CASE WHEN p.state = 'completed'
                 THEN pi.qty * pi.price_at_purchase
                 ELSE 0 END
        ), 0) AS revenue
    FROM merchants AS m
    LEFT JOIN goods          AS g  ON g.merchant_id = m.merchant_id
    LEFT JOIN purchase_items AS pi ON pi.good_id = g.good_id
    LEFT JOIN purchases      AS p  ON p.purchase_id = pi.purchase_id
    GROUP BY m.merchant_id
)
SELECT
    v.merchant_id,
    v.completed_revenue,
    d.revenue AS direct_revenue,
    CASE WHEN v.completed_revenue = d.revenue THEN 'OK' ELSE 'MISMATCH' END AS check_result
FROM v_merchant_revenue AS v
INNER JOIN direct_revenue AS d ON d.merchant_id = v.merchant_id
ORDER BY v.merchant_id;

-- Выручка по выполненным заказам: топ-5 магазинов
SELECT merchant_id, shop_name, completed_orders_count,
       completed_revenue, goods_in_completed_orders
FROM v_merchant_revenue
ORDER BY completed_revenue DESC, merchant_id
LIMIT 5;

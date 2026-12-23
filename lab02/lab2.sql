-- =========================================================
-- Лабораторная работа №2
-- Наполнение базы маркетплейса и базовые выборки (вариант 2)
-- =========================================================

-- Фиксируем seed, чтобы случайные цены и остатки повторялись
-- при каждом запуске скрипта.
SELECT setseed(0.42);

ROLLBACK;

BEGIN;

-- ---------------------------------------------------------
-- 1. Очистка всех таблиц
-- ---------------------------------------------------------
TRUNCATE TABLE
    shipments,
    feedback,
    invoices,
    purchase_items,
    purchases,
    delivery_addresses,
    basket_items,
    baskets,
    stock_balances,
    goods,
    catalog_groups,
    merchants,
    accounts
RESTART IDENTITY CASCADE;

-- ---------------------------------------------------------
-- 2. Аккаунты — 120 записей
-- ---------------------------------------------------------
INSERT INTO accounts (login, pass_hash, given_name, family_name, registered_at)
SELECT
    'buyer' || lpad(g::text, 3, '0'),
    'sha256_' || md5(g::text),
    'Имя' || g,
    'Фамилия' || g,
    now() - ((g % 90) || ' days')::interval
FROM generate_series(1, 120) AS g;

-- ---------------------------------------------------------
-- 3. Магазины — 12 записей
-- ---------------------------------------------------------
INSERT INTO merchants (owner_account_id, shop_name, about)
SELECT
    g,
    'Магазин ' || lpad(g::text, 2, '0'),
    CASE WHEN g % 4 = 0 THEN NULL ELSE 'Ассортимент магазина №' || g END
FROM generate_series(1, 12) AS g;

-- ---------------------------------------------------------
-- 4. Группы каталога — 12 записей (4 корневые, 8 дочерних)
-- ---------------------------------------------------------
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

-- ---------------------------------------------------------
-- 5. Товары — 1500 записей (по 125 на каждую группу)
-- ---------------------------------------------------------
INSERT INTO goods
    (merchant_id, group_id, good_name, details, unit_price, available, created_at)
SELECT
    ((g - 1) % 12) + 1,
    ((g - 1) % 12) + 1,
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

-- ---------------------------------------------------------
-- 6. Остатки — 1500 записей
-- ---------------------------------------------------------
INSERT INTO stock_balances (good_id, on_hand, last_change)
SELECT
    g,
    (25 + random() * 55)::integer,
    now() - ((g % 30) || ' days')::interval
FROM generate_series(1, 1500) AS g;

-- ---------------------------------------------------------
-- 7. Корзины — 120 записей
-- ---------------------------------------------------------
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

-- ---------------------------------------------------------
-- 8. Позиции корзин — 360 записей (по 3 на корзину)
-- ---------------------------------------------------------
INSERT INTO basket_items (basket_id, good_id, qty, put_at)
SELECT
    b.g,
    ((b.g * 11 + n * 29 - 1) % 1500) + 1,
    (n % 3) + 1,
    now() - ((b.g % 14) || ' days')::interval
FROM generate_series(1, 120) AS b(g)
CROSS JOIN generate_series(1, 3) AS n;

-- ---------------------------------------------------------
-- 9. Адреса доставки — 120 записей (по одному на аккаунт)
-- ---------------------------------------------------------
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

-- ---------------------------------------------------------
-- 10. Заказы — 1200 записей
-- ---------------------------------------------------------
INSERT INTO purchases (account_id, address_id, state)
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
    END
FROM generate_series(1, 1200) AS g;

-- ---------------------------------------------------------
-- 11. Позиции заказов — 3600 записей (по 3 на заказ)
-- ---------------------------------------------------------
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

-- ---------------------------------------------------------
-- 12. Счета — по одному на заказ, сумма по позициям
-- ---------------------------------------------------------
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
            THEN p.created_at + interval '2 hours'
        ELSE NULL
    END
FROM purchases AS p
INNER JOIN (
    SELECT purchase_id, SUM(qty * price_at_purchase) AS total
    FROM purchase_items
    GROUP BY purchase_id
) AS t ON t.purchase_id = p.purchase_id;

-- ---------------------------------------------------------
-- 13. Отгрузки — по одной на заказ
-- ---------------------------------------------------------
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

-- ---------------------------------------------------------
-- 14. Отзывы — 600 записей на товары 1..600
-- ---------------------------------------------------------
INSERT INTO feedback (account_id, good_id, stars, comment, created_at)
SELECT
    ((g * 7 - 1) % 120) + 1,
    g,
    (g % 5) + 1,
    CASE WHEN g % 4 = 0 THEN NULL ELSE 'Отзыв на товар №' || g END,
    now() - ((g % 60) || ' days')::interval
FROM generate_series(1, 600) AS g;

COMMIT;

-- ---------------------------------------------------------
-- Контроль количества записей
-- ---------------------------------------------------------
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
ORDER BY records DESC, table_name;

-- =========================================================
-- Базовые выборки
-- =========================================================

-- 1. DISTINCT и псевдонимы: какие группы имеют товары в наличии
--    и без наличия
SELECT DISTINCT
    c.group_name AS category,
    g.available  AS in_stock
FROM goods AS g
INNER JOIN catalog_groups AS c ON c.group_id = g.group_id
ORDER BY category, in_stock;

-- 2. AND / OR со скобками: активные товары из трёх групп
--    либо с ценой в диапазоне
SELECT good_id, good_name, unit_price, group_id, available
FROM goods
WHERE available = TRUE
  AND (group_id IN (5, 6, 7)
       OR unit_price BETWEEN 4000 AND 6000)
ORDER BY unit_price DESC, good_id
LIMIT 15;

-- 3. BETWEEN: цена в диапазоне включительно
SELECT good_id, good_name, unit_price
FROM goods
WHERE unit_price BETWEEN 8000 AND 12000
ORDER BY unit_price ASC, good_id
LIMIT 15;

-- 4. IN: товары из выбранных групп
SELECT good_id, good_name, group_id, unit_price
FROM goods
WHERE group_id IN (5, 8, 11)
ORDER BY good_id
LIMIT 15;

-- 5. ILIKE: поиск по названию без учёта регистра
SELECT good_id, good_name
FROM goods
WHERE good_name ILIKE '%набор%'
ORDER BY good_id
LIMIT 15;

-- 6. IS NULL и COALESCE: товары без описания
SELECT
    good_id,
    good_name,
    COALESCE(details, 'Описание не заполнено') AS details_text
FROM goods
WHERE details IS NULL
ORDER BY good_id
LIMIT 15;

-- 7. Сортировка по двум столбцам
SELECT good_id, good_name, available, unit_price
FROM goods
WHERE group_id = 5
ORDER BY available DESC, unit_price DESC, good_id
LIMIT 15;

-- 8. LIMIT и OFFSET: третья страница по 15 записей
SELECT good_id, good_name, unit_price
FROM goods
WHERE available = TRUE
ORDER BY good_id
LIMIT 15 OFFSET 30;

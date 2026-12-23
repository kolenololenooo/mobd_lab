# Лабораторная работа №3. Соединения, агрегация, подзапросы, CTE и представления

> [К оглавлению](../README.md) · Предыдущая: [ЛР2](../lab02/README_LR2.md) · Следующая: [ЛР4](../lab04/README_LR4.md)

Третья работа использует наполненную базу из лабораторной №2: строит отчёты
по нескольким таблицам, осваивает агрегатные функции и `HAVING`, три вида
подзапросов, обычные и рекурсивные CTE, а затем оформляет повторяющиеся отчёты
в виде представлений.

## Постановка задачи

| № | Пункт ТЗ | Что проверяется | Место в `lab3.sql` |
|---:|---|---|---|
| 1 | `INNER JOIN` четырёх таблиц | Товар, группа, магазин и складской остаток в одном отчёте | Раздел 1 |
| 2 | `LEFT JOIN`: товары без отзывов | Антисоединение через `LEFT JOIN ... IS NULL` | Раздел 2 |
| 3 | Агрегация по группам | `COUNT`, `AVG`, `MIN`, `MAX`, `GROUP BY` | Раздел 3 |
| 4 | `HAVING` | Магазины с выручкой свыше 5 млн руб. по оплаченным заказам | Раздел 4 |
| 5 | Скалярный подзапрос | Товары дороже средней цены каталога | Раздел 5.1 |
| 6 | Подзапрос с `IN` | Магазины, у которых есть товары в заданных группах | Раздел 5.2 |
| 7 | Коррелированный `EXISTS` | Группы, где есть товар дешевле 6000 руб. | Раздел 5.3 |
| 8 | Коррелированный `NOT EXISTS` | Аккаунты без отзывов | Раздел 5.4 |
| 9 | Обычный CTE | Выручка магазинов и средняя оценка их товаров | Раздел 6.1 |
| 10 | Рекурсивный CTE | Дерево групп каталога с уровнями и путём | Раздел 6.2 |
| 11 | Три представления | `v_group_stats`, `v_merchant_revenue`, `v_goods_without_feedback` | Раздел 7 |
| 12 | Согласованность представления | `v_merchant_revenue` совпадает с прямым расчётом | Контрольный запрос после раздела 7 |

## Цель работы

Научиться получать аналитические отчёты из нормализованной схемы: соединять
несколько таблиц, считать агрегаты и фильтровать группы, писать подзапросы
и CTE, а также сохранять запросы как представления для повторного использования.

## Запуск

Скрипт выполняется в базе `marketplace_v2` после работ №1 и №2. Команда
запускается из корня проекта `лабы 2`:

```bash
psql -U postgres -d marketplace_v2 -v ON_ERROR_STOP=1 -f lab03/lab3.sql
```

Порядок выполнения:

1. [`../lab01/lab1.sql`](../lab01/lab1.sql) — схема;
2. [`../lab02/lab2.sql`](../lab02/lab2.sql) — наполнение;
3. `lab03/lab3.sql` — отчёты и представления.

## Ход выполнения

### 1. `INNER JOIN` четырёх таблиц

```sql
SELECT
    g.good_id, g.good_name, g.unit_price,
    c.group_name, m.shop_name, sb.on_hand
FROM goods AS g
INNER JOIN catalog_groups AS c  ON c.group_id = g.group_id
INNER JOIN merchants      AS m  ON m.merchant_id = g.merchant_id
INNER JOIN stock_balances AS sb ON sb.good_id = g.good_id
WHERE g.available
ORDER BY g.good_id
LIMIT 15;
```

Соединяются товар, его группа каталога, магазин-владелец и остаток склада.
Условие `g.available` оставляет только товары в продаже. Первая строка отчёта:
товар 1 «Модель 1», 22 673.93 руб., группа «Электроника», магазин «Магазин 01»,
на складе 44 шт. Всего показано 15 строк (товары 1–12, 14, 15, 16; товар 13
снят с продажи).

### 2. `LEFT JOIN`: товары без отзывов

```sql
SELECT g.good_id, g.good_name, g.unit_price, f.feedback_count, f.avg_stars
FROM goods AS g
LEFT JOIN (
    SELECT good_id, COUNT(*) AS feedback_count, ROUND(AVG(stars), 2) AS avg_stars
    FROM feedback
    GROUP BY good_id
) AS f ON f.good_id = g.good_id
WHERE f.good_id IS NULL
ORDER BY g.good_id
LIMIT 15;
```

Сначала отзывы сворачиваются в подзапрос по каждому товару, затем
`LEFT JOIN` оставляет все товары, а условие `f.good_id IS NULL` отбирает те,
для которых отзывов нет. Первые строки — товары 601–615 («Модель 601»,
«Изделие 602» и т. д.), потому что отзывы в работе №2 заведены на товары
1–600. Отдельный счётчик `goods_without_feedback` возвращает 900.

### 3. Агрегация по группам каталога

```sql
SELECT
    c.group_id, c.group_name,
    COUNT(g.good_id)            AS goods_count,
    ROUND(AVG(g.unit_price), 2) AS avg_price,
    MIN(g.unit_price)           AS min_price,
    MAX(g.unit_price)           AS max_price
FROM catalog_groups AS c
LEFT JOIN goods AS g ON g.group_id = c.group_id
GROUP BY c.group_id, c.group_name
ORDER BY avg_price DESC, c.group_id;
```

`LEFT JOIN` здесь страхует от потери групп без товаров, но в текущих данных
в каждой группе ровно по 125 товаров. Результат (12 строк):

| Группа | Товаров | Средняя цена | Мин. цена | Макс. цена |
|---|---:|---:|---:|---:|
| Книги и хобби | 125 | 16 925.53 | 1548.84 | 29 954.92 |
| Электроника | 125 | 16 879.54 | 2059.77 | 29 860.16 |
| Аудиотехника | 125 | 16 464.79 | 1783.89 | 29 992.81 |
| Настольные игры | 125 | 16 062.39 | 1673.03 | 29 873.89 |
| Верхняя одежда | 125 | 15 912.79 | 1636.84 | 29 886.25 |
| Ноутбуки | 125 | 15 843.10 | 1619.51 | 29 888.35 |
| Художественная литература | 125 | 15 677.86 | 1633.98 | 29 958.71 |
| Дом и кухня | 125 | 15 541.79 | 1630.35 | 29 810.66 |
| Смартфоны | 125 | 15 534.99 | 1693.86 | 29 987.62 |
| Одежда и стиль | 125 | 15 394.56 | 1765.64 | 29 925.50 |
| Кухня | 125 | 14 917.36 | 2035.40 | 29 990.95 |
| Освещение | 125 | 14 862.02 | 1811.86 | 29 818.05 |

### 4. `HAVING`: магазины с выручкой выше 5 млн руб.

```sql
SELECT
    m.merchant_id, m.shop_name,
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
```

Выручка считается только по заказам в статусах `paid`, `sent`, `completed`
(три из шести статусов, 600 заказов из 1200). Порог 5 000 000 руб. проходят
6 магазинов:

| Магазин | Заказов | Выручка, руб. |
|---|---:|---:|
| Магазин 10 | 200 | 8 829 930.24 |
| Магазин 04 | 200 | 8 361 461.04 |
| Магазин 02 | 200 | 6 239 555.60 |
| Магазин 08 | 200 | 5 711 439.60 |
| Магазин 07 | 100 | 5 265 074.88 |
| Магазин 01 | 100 | 5 076 087.84 |

### 5. Подзапросы трёх видов

**Скалярный подзапрос** сравнивает цену товара со средней ценой всего каталога:

```sql
SELECT g.good_id, g.good_name, g.unit_price,
       (SELECT ROUND(AVG(g2.unit_price), 2) FROM goods AS g2) AS avg_catalog_price
FROM goods AS g
WHERE g.unit_price > (SELECT AVG(g2.unit_price) FROM goods AS g2)
ORDER BY g.unit_price DESC, g.good_id
LIMIT 15;
```

Средняя цена каталога — 15 834.73 руб. Первые строки: товар 595 «Позиция 595»
(29 992.81), товар 668 «Комплект 668» (29 990.95), товар 1182 «Изделие 1182»
(29 988.35), далее товар 785 и товар 994.

**Подзапрос с `IN`** ищет магазины, у которых есть товары в группах «Смартфоны»,
«Кухня» и «Настольные игры»:

```sql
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
```

При наполнении из работы №2 группа товара совпадает с номером магазина,
поэтому возвращаются 3 строки: «Магазин 05», «Магазин 08», «Магазин 11».
После перераспределения групп в работе №4 этот же запрос вернёт все 12
магазинов — в каждой группе появятся товары каждого магазина.

**Коррелированный `EXISTS`** находит группы, где есть хотя бы один товар
дешевле 6000 руб.:

```sql
SELECT c.group_id, c.group_name
FROM catalog_groups AS c
WHERE EXISTS (
    SELECT 1 FROM goods AS g
    WHERE g.group_id = c.group_id AND g.unit_price < 6000
)
ORDER BY c.group_id;
```

Условие во внутреннем запросе ссылается на `c.group_id` внешнего запроса.
Результат — все 12 групп.

**Коррелированный `NOT EXISTS`** ищет аккаунты, не оставившие ни одного отзыва:

```sql
SELECT a.account_id, a.login, a.given_name, a.family_name
FROM accounts AS a
WHERE NOT EXISTS (
    SELECT 1 FROM feedback AS f WHERE f.account_id = a.account_id
)
ORDER BY a.account_id
LIMIT 15;
```

Результат пуст (0 строк): номера аккаунтов в отзывах вычисляются как
`((g * 7 - 1) % 120) + 1`, а так как 7 взаимно просто со 120, при `g = 1..600`
встречаются все 120 аккаунтов. Запрос при этом корректен и пригодится, если
данные изменятся.

### 6. Общие табличные выражения

**Обычный CTE** объединяет два независимых агрегата — выручку по заказам
и отзывы по товарам магазина — и выводит топ-5:

```sql
WITH merchant_revenue AS (
    SELECT g.merchant_id,
           SUM(pi.qty * pi.price_at_purchase) AS revenue,
           COUNT(*) AS sold_positions
    FROM purchase_items AS pi
    INNER JOIN goods AS g ON g.good_id = pi.good_id
    INNER JOIN purchases AS p ON p.purchase_id = pi.purchase_id
                             AND p.state IN ('paid', 'sent', 'completed')
    GROUP BY g.merchant_id
),
merchant_feedback AS (
    SELECT g.merchant_id,
           ROUND(AVG(f.stars), 2) AS avg_stars,
           COUNT(f.feedback_id)   AS feedback_count
    FROM feedback AS f
    INNER JOIN goods AS g ON g.good_id = f.good_id
    GROUP BY g.merchant_id
)
SELECT m.merchant_id, m.shop_name, mr.revenue, mr.sold_positions,
       COALESCE(mf.avg_stars, 0) AS avg_stars,
       COALESCE(mf.feedback_count, 0) AS feedback_count
FROM merchant_revenue AS mr
INNER JOIN merchants AS m ON m.merchant_id = mr.merchant_id
LEFT JOIN merchant_feedback AS mf ON mf.merchant_id = m.merchant_id
ORDER BY mr.revenue DESC, m.merchant_id
LIMIT 5;
```

Первые пять строк совпадают с топом из `HAVING`: Магазин 10 (8 829 930.24),
Магазин 04 (8 361 461.04), Магазин 02 (6 239 555.60), Магазин 08 (5 711 439.60),
Магазин 07 (5 265 074.88, 100 позиций). У каждого магазина `avg_stars = 3.00`
и `feedback_count = 50`: отзывы распределены по 50 на магазин, оценки
расположены равномерно от 1 до 5. `LEFT JOIN` с `COALESCE` оставляет магазин
в отчёте, даже если у его товаров ещё нет отзывов.

**Рекурсивный CTE** обходит дерево `catalog_groups`:

```sql
WITH RECURSIVE group_tree AS (
    SELECT group_id, parent_group_id, group_name,
           1::INTEGER AS level, group_name::TEXT AS full_path
    FROM catalog_groups
    WHERE parent_group_id IS NULL
    UNION ALL
    SELECT child.group_id, child.parent_group_id, child.group_name,
           parent.level + 1,
           parent.full_path || ' / ' || child.group_name
    FROM catalog_groups AS child
    INNER JOIN group_tree AS parent ON parent.group_id = child.parent_group_id
)
SELECT group_id, level,
       repeat('    ', level - 1) || group_name AS tree_view,
       full_path,
       (SELECT COUNT(*) FROM goods AS g
         WHERE g.group_id = group_tree.group_id) AS goods_count
FROM group_tree
ORDER BY full_path;
```

Возвращаются 12 строк: 4 корневые группы с `level = 1` и 8 дочерних
с `level = 2`. Например, «Дом и кухня» → «Дом и кухня / Освещение»,
«Электроника» → «Электроника / Аудиотехника». Столбец `tree_view` добавляет
отступ из четырёх пробелов на каждый уровень, `full_path` хранит путь строкой,
`goods_count` для каждой группы равен 125.

### 7. Представления

Перед созданием старые версии представлений удаляются:

```sql
DROP VIEW IF EXISTS v_merchant_revenue CASCADE;
DROP VIEW IF EXISTS v_goods_without_feedback CASCADE;
DROP VIEW IF EXISTS v_group_stats CASCADE;
```

1. **`v_group_stats`** — статистика по группам: количество товаров, средняя,
минимальная и максимальная цена, суммарный остаток на складе
(`COALESCE(SUM(sb.on_hand), 0)`). Это представление из раздела 3, расширенное
подзапросом остатков.

2. **`v_merchant_revenue`** — выручка магазина только по выполненным заказам
(`completed`):

   ```sql
   CREATE VIEW v_merchant_revenue AS
   SELECT
       m.merchant_id, m.shop_name,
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
   ```

   Условие `p.state = 'completed'` стоит в `ON` у `LEFT JOIN`, а не в `WHERE`:
   иначе магазины без выполненных заказов исчезли бы из отчёта. Из-за этого
   в строках без заказов `p.purchase_id` равен `NULL`, и `SUM` считает только
   строки с `CASE WHEN p.purchase_id IS NOT NULL`. Второе `COUNT(DISTINCT CASE ...)`
   не учитывает `NULL` и потому даёт 25 товаров в выполненных заказах.

   Топ-5 магазинов по выполненной выручке:

   | Магазин | Выполненных заказов | Выручка, руб. | Товаров в заказах |
   |---|---:|---:|---:|
   | Магазин 04 | 100 | 4 774 298.28 | 25 |
   | Магазин 10 | 100 | 3 851 100.72 | 25 |
   | Магазин 11 | 100 | 3 255 744.40 | 25 |
   | Магазин 05 | 100 | 2 790 025.68 | 25 |
   | Магазин 03 | 100 | 1 608 510.12 | 25 |

   Магазины 1, 2, 6, 7, 8 и 12 при текущем наполнении не имеют выполненных
   заказов и получают 0.

3. **`v_goods_without_feedback`** — товары без отзывов с названием группы
   и магазина. Представление повторяет антисоединение из раздела 2 и содержит
   900 строк.

**Контроль представления.** После создания сравнивается выручка из
`v_merchant_revenue` с прямым расчётом по тем же таблицам, где условие
`p.state = 'completed'` перенесено в `CASE`:

```sql
-- итоговый запрос для всех 12 магазинов
SELECT v.merchant_id, v.completed_revenue,
       d.revenue AS direct_revenue,
       CASE WHEN v.completed_revenue = d.revenue THEN 'OK' ELSE 'MISMATCH' END AS check_result
FROM v_merchant_revenue AS v
INNER JOIN direct_revenue AS d ON d.merchant_id = v.merchant_id
ORDER BY v.merchant_id;
```

Все 12 строк получают `OK`, значения расходятся только в нулях: например,
Магазин 01 — 0 у обоих вариантов, Магазин 04 — 4 774 298.28 у обоих.

## Полученные результаты

| Блок | Строк | Ключевой результат |
|---|---:|---|
| 1. `INNER JOIN` | 15 показано | товар 1, «Электроника», «Магазин 01», остаток 44 |
| 2. `LEFT JOIN` | 15 показано, 900 всего | товары без отзывов начинаются с 601 |
| 3. Агрегация | 12 | максимальная средняя цена — «Книги и хобби», 16 925.53 |
| 4. `HAVING` | 6 | лидер — Магазин 10, 8 829 930.24 |
| 5.1 Скалярный подзапрос | 15 показано | средняя цена каталога 15 834.73 |
| 5.2 `IN` | 3 | Магазины 05, 08, 11 (до перераспределения групп) |
| 5.3 `EXISTS` | 12 | все группы имеют товар дешевле 6000 |
| 5.4 `NOT EXISTS` | 0 | у каждого аккаунта есть отзыв |
| 6.1 CTE | 5 | топ совпадает с `HAVING`; `avg_stars = 3.00`, отзывов 50 |
| 6.2 Рекурсивный CTE | 12 | 4 корня, 8 дочерних групп |
| 7. Представления | 3 создано | `v_goods_without_feedback` содержит 900 строк |
| Контроль представления | 12 | все `check_result = OK` |

Все представления после запуска остаются в базе `marketplace_v2`;
в лабораторной №7 они создаются заново уже в итоговой сборке.

## Самопроверка

Проверка созданных представлений:

```sql
SELECT table_name
FROM information_schema.views
WHERE table_schema = 'public'
ORDER BY table_name;
```

Ожидаются `v_goods_without_feedback`, `v_group_stats`, `v_merchant_revenue`.

Проверка количества строк в представлениях:

```sql
SELECT 'v_group_stats'                AS view_name, COUNT(*) AS rows FROM v_group_stats
UNION ALL
SELECT 'v_merchant_revenue',                          COUNT(*) FROM v_merchant_revenue
UNION ALL
SELECT 'v_goods_without_feedback',                    COUNT(*) FROM v_goods_without_feedback;
```

Ожидается 12, 12 и 900 строк соответственно.

Сверка `v_group_stats` с исходной таблицей:

```sql
SELECT COUNT(*) AS mismatches
FROM v_group_stats AS v
WHERE v.goods_count <> (SELECT COUNT(*) FROM goods AS g
                         WHERE g.group_id = v.group_id)
   OR v.total_on_hand <> (SELECT COALESCE(SUM(sb.on_hand), 0)
                            FROM goods AS g
                            JOIN stock_balances AS sb ON sb.good_id = g.good_id
                           WHERE g.group_id = v.group_id);
```

Ожидается 0. Аналогично можно убедиться, что `v_goods_without_feedback`
не содержит товаров с отзывами:

```sql
SELECT COUNT(*) AS wrong_rows
FROM v_goods_without_feedback AS v
WHERE EXISTS (SELECT 1 FROM feedback AS f WHERE f.good_id = v.good_id);
```

Ожидается 0.

## Замечания и границы применимости

- Все числа в разделе «Полученные результаты» относятся к состоянию базы
  сразу после [`../lab02/lab2.sql`](../lab02/lab2.sql). В работе №4 товары
  распределяются по группам заново, а заказы разносятся по 150 дням, поэтому
  после неё ответы запросов 5.2 (магазины по группам) и `v_merchant_revenue`
  изменятся, хотя сами запросы и представления останутся корректными.
- Представления `v_*` не материализуются: при каждом обращении PostgreSQL
  выполняет их запрос заново, поэтому они всегда отражают актуальные данные.
- В `v_merchant_revenue` намеренно используется `LEFT JOIN` с условием
  в `ON` и защитный `CASE WHEN p.purchase_id IS NOT NULL` — без него магазины
  без выполненных заказов пропадали бы из отчёта или получали неверный
  `completed_orders_count`.
- Подзапрос `NOT EXISTS` для аккаунтов без отзывов даёт пустой результат
  на учебных данных; это ожидаемо и не считается ошибкой.
- Представления из этой работы создаются с `DROP VIEW IF EXISTS`, поэтому
  повторный запуск скрипта не завершается ошибкой. Предупреждения `psql`
  о несуществующем представлении при первом запуске безобидны.

## Состав папки

| Файл | Что содержит |
|---|---|
| [`lab3.sql`](lab3.sql) | Соединения, агрегаты, подзапросы, CTE, три представления |
| [`README_LR3.md`](README_LR3.md) | Пояснение к работе |
| [`../lab02/README_LR2.md`](../lab02/README_LR2.md) | Предыдущая работа — наполнение базы |
| [`../lab04/README_LR4.md`](../lab04/README_LR4.md) | Следующая работа — оконные функции |
| [`../README.md`](../README.md) | Оглавление проекта |

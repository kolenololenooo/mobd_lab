# Лабораторная работа №4. Оконные функции и аналитика маркетплейса

> [К оглавлению](../README.md) · Предыдущая: [ЛР3](../lab03/README_LR3.md) · Следующая: [ЛР5](../lab05/README_LR5.md)

Четвёртая работа посвящена аналитическим запросам с оконными функциями:
ранжированию, нарастающему итогу, сравнению соседних дней и расчёту доли
магазина в выручке группы. Перед этим данные подготавливаются так, чтобы
у аналитики появился временной и продуктовый смысл.

## Постановка задачи

| № | Пункт ТЗ | Что проверяется | Место в `lab4.sql` |
|---:|---|---|---|
| 1 | Подготовить данные по датам и группам | 1200 заказов на 150 днях; в каждой группе 125 товаров всех 12 магазинов | Раздел 0 |
| 2 | `ROW_NUMBER`, `RANK`, `DENSE_RANK` | Разница функций при равных значениях и в реальной выборке | Раздел 1 |
| 3 | Топ-3 товара в каждой группе | `ROW_NUMBER() OVER (PARTITION BY ...)` + CTE | Раздел 2 |
| 4 | Нарастающий итог выручки по дням | `SUM(...) OVER (ORDER BY day ROWS BETWEEN ...)` | Раздел 3 |
| 5 | Доля магазина в выручке его группы | Оконный `SUM` с `PARTITION BY group_id` | Раздел 4 |
| 6 | `LAG` и `LEAD` | Сравнение выручки с предыдущим и следующим днём по календарю | Раздел 5 |
| 7 | Одна задача двумя способами | Оконный `AVG() OVER` и `GROUP BY` + соединение | Раздел 6 |
| 8 | Согласованность статусов | Выручка учитывает `paid`, `sent`, `completed` | Разделы 3–6 |

## Цель работы

Освоить оконные функции как инструмент аналитики: научиться нумеровать строки
внутри групп, считать накопительные суммы и доли без самосоединений, сравнивать
значения соседних периодов и проверять один расчёт разными способами.

## Запуск

Скрипт выполняется в базе `marketplace_v2` после лабораторных №1–3. Команда
запускается из корня проекта `лабы 2`:

```bash
psql -U postgres -d marketplace_v2 -v ON_ERROR_STOP=1 -f lab04/lab4.sql
```

Порядок выполнения:

1. [`../lab01/lab1.sql`](../lab01/lab1.sql) — схема;
2. [`../lab02/lab2.sql`](../lab02/lab2.sql) — наполнение;
3. [`../lab03/lab3.sql`](../lab03/lab3.sql) — соединения и представления;
4. `lab04/lab4.sql` — подготовка данных и аналитика.

## Ход выполнения

### 0. Подготовка данных

Три изменения готовят данные для содержательной аналитики.

**Даты заказов.** 1200 заказов распределяются по последним 150 дням:

```sql
UPDATE purchases
SET created_at =
        date_trunc('day', now())
      - ((purchase_id % 150) || ' days')::interval
      + ((purchase_id % 9) || ' hours')::interval;
```

Модуль `purchase_id % 150` даёт 150 остатков, каждый встречается 8 раз, поэтому
получается по 8 заказов в сутки (1200 = 8 × 150). Час заказа — от 0 до 8.
Контрольный запрос показывает: `purchases_total = 1200`, `distinct_days = 150`,
`first_day = 2026-07-27`, `last_day = 2026-12-23` (даты в момент выполнения).

**Время оплаты счетов.** Для оплаченных счетов (`state = 'settled'`) время
оплаты выставляется на 3 часа позже создания заказа:

```sql
UPDATE invoices AS i
SET settled_at = p.created_at + interval '3 hours'
FROM purchases AS p
WHERE p.purchase_id = i.purchase_id
  AND i.state = 'settled';
```

Обновляется 600 счетов — столько же, сколько заказов в статусах `paid`, `sent`,
`completed`.

**Перераспределение групп каталога.** В работе №2 группа товара совпадала
с номером его магазина. Теперь группа пересчитывается:

```sql
UPDATE goods
SET group_id =
    ((((good_id - 1) / 12) + ((good_id - 1) % 12)) % 12) + 1;
```

В каждом блоке из 12 соседних товаров все 12 магазинов (`merchant_id = (g - 1) % 12 + 1`)
попадают в разные группы, и по мере движения по каталогу группа сдвигается.
В результате в каждой из 12 групп оказывается 125 товаров и присутствуют товары
всех 12 магазинов. Контрольный запрос подтверждает: `groups_total = 12`,
`min_goods_in_group = 125`, `max_goods_in_group = 125`,
`groups_with_all_merchants = 12`.

### 1. `ROW_NUMBER`, `RANK` и `DENSE_RANK`

На демонстрационном наборе `VALUES (250), (250), (180), (180), (90)` видно
различие функций:

| `value` | `row_number` | `rank` | `dense_rank` |
|---:|---:|---:|---:|
| 250 | 1 | 1 | 1 |
| 250 | 2 | 1 | 1 |
| 180 | 3 | 3 | 2 |
| 180 | 4 | 3 | 2 |
| 90 | 5 | 5 | 3 |

- `ROW_NUMBER` просто нумерует строки, дубликаты получают разные номера.
- `RANK` даёт одинаковый номер равным значениям и пропускает следующий номер
  (после двух единиц сразу тройка).
- `DENSE_RANK` тоже даёт одинаковый номер равным значениям, но не делает пропусков.

Затем функции применяются к реальной выборке — товарам группы «Смартфоны»
(`group_id = 5`) с сортировкой по цене:

```sql
SELECT c.group_name, g.good_name, g.unit_price,
       ROW_NUMBER() OVER w AS row_number,
       RANK()       OVER w AS rank,
       DENSE_RANK() OVER w AS dense_rank
FROM goods AS g
INNER JOIN catalog_groups AS c ON c.group_id = g.group_id
WHERE g.group_id = 5
WINDOW w AS (PARTITION BY g.group_id ORDER BY g.unit_price DESC, g.good_id)
ORDER BY g.unit_price DESC, g.good_id
LIMIT 20;
```

Первые строки: «Модель 116» (29 868.14) — 1, «Набор 559» (29 815.61) — 2,
«Комплект 293» (29 811.33) — 3, «Позиция 1390» (29 170.45) — 4,
«Комплект 393» (29 008.69) — 5. В показанных строках цены различны, поэтому все
три номера совпадают, а `RANK` и `DENSE_RANK` ведут себя как `ROW_NUMBER`;
на данных с равными ценами номера разошлись бы, как в демонстрационном примере
выше. Секция `WINDOW w AS (...)` позволяет не повторять определение окна
в каждом столбце.

### 2. Три самых дорогих товара в каждой группе

```sql
WITH ranked_goods AS (
    SELECT c.group_name, g.good_id, g.good_name, g.unit_price,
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
```

Оконная функция нумерует товары внутри каждой группы, а внешний запрос оставляет
только строки с `price_rank <= 3` — получается 12 × 3 = 36 строк. Если бы
`ROW_NUMBER` заменили на `RANK`, при равных ценах строк могло бы оказаться
больше трёх. Примеры результата:

| Группа | Ранг | Товар | Цена |
|---|---:|---|---:|
| Аудиотехника | 1 | Модель 151 | 29 898.05 |
| Аудиотехника | 2 | Позиция 960 | 29 886.25 |
| Аудиотехника | 3 | Изделие 317 | 29 844.17 |
| Книги и хобби | 1 | Комплект 668 | 29 990.95 |
| Кухня | 1 | Позиция 595 | 29 992.81 |
| Смартфоны | 1 | Модель 116 | 29 868.14 |
| Художественная литература | 1 | Позиция 785 | 29 987.62 |
| Электроника | 1 | Комплект 433 | 29 824.56 |

Полный вывод содержит все 12 групп по 3 строки.

### 3. Нарастающий итог выручки по дням

```sql
WITH daily_revenue AS (
    SELECT p.created_at::date                 AS day,
           SUM(pi.qty * pi.price_at_purchase) AS day_revenue
    FROM purchases AS p
    INNER JOIN purchase_items AS pi ON pi.purchase_id = p.purchase_id
    WHERE p.state IN ('paid', 'sent', 'completed')
    GROUP BY p.created_at::date
)
SELECT day, day_revenue,
       SUM(day_revenue) OVER (
           ORDER BY day
           ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
       ) AS running_total
FROM daily_revenue
ORDER BY day
LIMIT 30;
```

`CTE` считает выручку за день, а оконная сумма накапливает её от первого дня
до текущего. Фрагмент результата (показано 30 строк):

| День | Выручка за день | Нарастающий итог |
|---|---:|---:|
| 2026-07-29 | 695 698.08 | 695 698.08 |
| 2026-07-31 | 395 450.64 | 1 091 148.72 |
| 2026-08-01 | 515 505.92 | 1 606 654.64 |
| 2026-08-04 | 827 356.68 | 2 434 011.32 |
| 2026-08-06 | 515 119.56 | 2 949 130.88 |
| 2026-08-07 | 757 227.28 | 3 706 358.16 |
| 2026-08-10 | 1 163 332.20 | 4 869 690.36 |
| … | … | … |
| 2026-08-25 | 714 175.52 | 10 532 680.44 |
| … | … | … |
| 2026-09-24 | 689 026.68 | 21 429 425.08 |

Тонкость: 150 дней в наборе, но выручка есть только у 75 из них. Причина —
модуль `purchase_id % 6` задаёт статус заказа, а `150 % 6 = 0`, поэтому у дней
с одним и тем же остатком от деления на 6 одинаковый набор статусов; выручку
дают только остатки 0, 1 и 3 (`completed`, `sent`, `paid`), то есть половина
дней. Пропущенные даты в отчёте отсутствуют — нарастающий итог идёт по списку
дней с выручкой, а не по всем календарным дням.

### 4. Доля магазина в выручке его группы

```sql
WITH merchant_group_revenue AS (
    SELECT c.group_id, c.group_name, m.merchant_id, m.shop_name,
           SUM(pi.qty * pi.price_at_purchase) AS revenue
    FROM merchants AS m
    INNER JOIN goods          AS g  ON g.merchant_id = m.merchant_id
    INNER JOIN catalog_groups AS c  ON c.group_id = g.group_id
    INNER JOIN purchase_items AS pi ON pi.good_id = g.good_id
    INNER JOIN purchases      AS p  ON p.purchase_id = pi.purchase_id
                                   AND p.state IN ('paid', 'sent', 'completed')
    GROUP BY c.group_id, c.group_name, m.merchant_id, m.shop_name
)
SELECT group_name, shop_name, revenue,
       SUM(revenue) OVER (PARTITION BY group_id) AS group_revenue,
       ROUND(100.0 * revenue / SUM(revenue) OVER (PARTITION BY group_id), 2) AS share_pct
FROM merchant_group_revenue
ORDER BY group_name, revenue DESC, shop_name;
```

После перераспределения групп в каждой из 12 групп продают все 12 магазинов,
поэтому отчёт содержит 144 строки. Внутри каждой группы оконный `SUM` повторяет
общую выручку группы во всех её строках — это позволяет посчитать процент без
отдельного подзапроса и соединения. Пример по группе «Смартфоны»:

| Магазин | Выручка, руб. | Выручка группы | Доля, % |
|---|---:|---:|---:|
| Магазин 10 | 752 957.28 | 4 550 872.80 | 16.55 |
| Магазин 02 | 660 070.72 | 4 550 872.80 | 14.50 |
| Магазин 01 | 521 020.56 | 4 550 872.80 | 11.45 |
| … | … | … | … |
| Магазин 12 | 128 758.08 | 4 550 872.80 | 2.83 |

Лидеры и аутсайдеры другие: в «Аудиотехнике» максимум у Магазина 10 (20.25%),
а в «Доме и кухне» — у Магазина 04 (20.92%). Сумма долей внутри каждой группы
даёт 100% (с учётом округления).

### 5. `LAG` и `LEAD`

```sql
WITH daily_revenue AS ( ... тот же CTE, что в разделе 3 ... )
SELECT day, day_revenue,
       LAG(day_revenue)  OVER (ORDER BY day) AS prev_day_revenue,
       LEAD(day_revenue) OVER (ORDER BY day) AS next_day_revenue,
       day_revenue - LAG(day_revenue) OVER (ORDER BY day) AS growth_abs,
       ROUND(100.0 * (day_revenue - LAG(day_revenue) OVER (ORDER BY day))
             / NULLIF(LAG(day_revenue) OVER (ORDER BY day), 0), 2) AS growth_pct
FROM daily_revenue
ORDER BY day
LIMIT 30;
```

`LAG` подставляет в строку выручку предыдущей даты из упорядоченного списка,
`LEAD` — следующей. У первой строки предыдущего значения нет (`NULL`). Делитель
защищён `NULLIF(..., 0)`, чтобы не возникло деления на ноль. Фрагмент:

| День | Выручка | Пред. день | След. день | Прирост, руб. | Прирост, % |
|---|---:|---:|---:|---:|---:|
| 2026-07-29 | 695 698.08 | — | 395 450.64 | — | — |
| 2026-07-31 | 395 450.64 | 695 698.08 | 515 505.92 | −300 247.44 | −43.16 |
| 2026-08-01 | 515 505.92 | 395 450.64 | 827 356.68 | +120 055.28 | +30.36 |
| 2026-08-04 | 827 356.68 | 515 505.92 | 515 119.56 | +311 850.76 | +60.49 |
| 2026-08-06 | 515 119.56 | 827 356.68 | 757 227.28 | −312 237.12 | −37.74 |

Так как строки идут по возрастанию даты, разность «текущий день минус
предыдущий» положительна при росте выручки. «Соседний день» здесь означает
соседнюю дату в списке дней с выручкой, а не календарные сутки.

### 6. Одна задача двумя способами

Задача — найти товары, цена которых выше средней цены их группы, и показать
отклонение от средней.

**Способ 6.1 — оконная функция:**

```sql
SELECT *
FROM (
    SELECT c.group_name, g.good_name, g.unit_price,
           ROUND(AVG(g.unit_price) OVER (PARTITION BY g.group_id), 2) AS avg_group_price,
           ROUND(g.unit_price - AVG(g.unit_price) OVER (PARTITION BY g.group_id), 2) AS price_diff
    FROM goods AS g
    INNER JOIN catalog_groups AS c ON c.group_id = g.group_id
) AS t
WHERE unit_price > avg_group_price
ORDER BY group_name, unit_price DESC, good_name
LIMIT 20;
```

**Способ 6.2 — `GROUP BY` + соединение с агрегирующим подзапросом:**

```sql
SELECT c.group_name, g.good_name, g.unit_price,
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
```

Оба запроса возвращают одинаковые 20 строк. Первая строка: «Аудиотехника»,
«Модель 151», 29 898.05, средняя по группе 15 023.96, отклонение 14 874.09.
Оконный вариант читается короче и не требует подзапроса с `GROUP BY`;
вариант с `GROUP BY` привычнее, если тот же агрегат нужен и в других отчётах.
Средние по группам здесь уже пересчитаны после перераспределения товаров,
поэтому они отличаются от таблицы из лабораторной №3.

## Полученные результаты

| Показатель | Значение |
|---|---|
| Заказов / дней с заказами | 1200 / 150 |
| Период заказов | 2026-07-27 … 2026-12-23 |
| Счетов с обновлённым `settled_at` | 600 |
| Групп / товаров в группе | 12 / 125 |
| Групп со всеми 12 магазинами | 12 |
| Строк в отчёте «топ-3 по группам» | 36 |
| Дней с выручкой из 150 | 75 |
| Строк в отчёте «доля магазина в группе» | 144 |
| Строк в отчёте `LAG` / `LEAD` (с ограничением) | 30 |
| Совпадение двух способов расчёта (6.1 и 6.2) | полное, по 20 строк |

## Самопроверка

Распределение заказов по дням и группам:

```sql
SELECT COUNT(*) AS days_with_orders,
       MIN(cnt) AS min_orders_per_day,
       MAX(cnt) AS max_orders_per_day
FROM (
    SELECT created_at::date AS day, COUNT(*) AS cnt
    FROM purchases
    GROUP BY created_at::date
) AS d;
```

Ожидается 150 дней, по 8 заказов в каждом. Товары по группам:

```sql
SELECT MIN(goods_count) AS min_goods,
       MAX(goods_count) AS max_goods,
       COUNT(*) FILTER (WHERE merchants_count = 12) AS groups_with_all_merchants
FROM (
    SELECT group_id, COUNT(*) AS goods_count, COUNT(DISTINCT merchant_id) AS merchants_count
    FROM goods
    GROUP BY group_id
) AS t;
```

Ожидается 125, 125 и 12 соответственно.

Дни с выручкой и полнота учёта статусов:

```sql
SELECT COUNT(DISTINCT p.created_at::date) AS revenue_days
FROM purchases AS p
WHERE p.state IN ('paid', 'sent', 'completed');
```

Ожидается 75. Проверка, что сумма долевых процентов по группам равна 100%:

```sql
WITH s AS (
    SELECT c.group_id, m.merchant_id,
           SUM(pi.qty * pi.price_at_purchase) AS revenue
    FROM merchants m
    JOIN goods g ON g.merchant_id = m.merchant_id
    JOIN catalog_groups c ON c.group_id = g.group_id
    JOIN purchase_items pi ON pi.good_id = g.good_id
    JOIN purchases p ON p.purchase_id = pi.purchase_id
                    AND p.state IN ('paid', 'sent', 'completed')
    GROUP BY c.group_id, m.merchant_id
),
shares AS (
    SELECT group_id,
           100.0 * revenue / SUM(revenue) OVER (PARTITION BY group_id) AS share_pct
    FROM s
)
SELECT group_id, ROUND(SUM(share_pct), 0) AS share_sum
FROM shares
GROUP BY group_id
ORDER BY group_id;
```

Ожидается 12 строк, в каждой `share_sum = 100`. Доля магазина считается оконной
функцией в CTE `shares`, а внешний `SUM` складывает уже готовые доли: вложить
оконную функцию прямо в аргумент агрегата PostgreSQL не разрешает.

Сверка двух вариантов запроса 6.1 и 6.2:

```sql
WITH window_variant AS (
    SELECT g.good_id
    FROM (
        SELECT g.good_id,
               g.unit_price,
               AVG(g.unit_price) OVER (PARTITION BY g.group_id) AS avg_group_price
        FROM goods AS g
    ) AS g
    WHERE g.unit_price > g.avg_group_price
), group_variant AS (
    SELECT g.good_id
    FROM goods AS g
    JOIN (SELECT group_id, AVG(unit_price) AS avg_price
            FROM goods GROUP BY group_id) AS a
      ON a.group_id = g.group_id
    WHERE g.unit_price > a.avg_price
)
SELECT (SELECT COUNT(*) FROM window_variant)  AS window_rows,
       (SELECT COUNT(*) FROM group_variant)   AS group_rows,
       (SELECT COUNT(*) FROM (
            SELECT good_id FROM window_variant
            EXCEPT
            SELECT good_id FROM group_variant) AS x) AS only_window,
       (SELECT COUNT(*) FROM (
            SELECT good_id FROM group_variant
            EXCEPT
            SELECT good_id FROM window_variant) AS y) AS only_group;
```

Ожидается: одинаковое число строк и по нулю в столбцах `only_window` и
`only_group`.

## Замечания и границы применимости

- Даты в отчётах зависят от `now()`: при запуске скрипта в другой день весь
  150-дневный период сдвинется, а конкретные даты изменятся. Числовые суммы
  и доли не зависят от даты запуска, так как цены и позиции заказов заданы
  в работе №2.
- Подготовительные `UPDATE` в разделе 0 рассчитаны на повторный запуск:
  даты заказов и время оплаты пересчитываются от текущего дня, а группа товара
  зависит только от `good_id`, поэтому повторное применение не накапливает
  сдвиг.
- В отчётах о выручке используются статусы `paid`, `sent`, `completed`.
  Отдельный расчёт только по `completed` выполняется в представлении
  `v_merchant_revenue` из работы №3 и в итоговой сборке №7 — смешивать эти
  показатели в одном отчёте нельзя.
- Из-за делимости 150 на 6 выручка присутствует лишь в 75 днях из 150;
  отчёты по дням (нарастающий итог, `LAG` / `LEAD`) работают по списку дней
  с выручкой, а не по календарю. Если нужны все 150 дат, следует соединять
  с календарём и подставлять нули.
- Средние цены по группам после перераспределения товаров отличаются от
  значений лабораторной №3 — это ожидаемо, поскольку изменился состав групп.

## Состав папки

| Файл | Что содержит |
|---|---|
| [`lab4.sql`](lab4.sql) | Подготовка данных, ранжирование, нарастающий итог, доли, `LAG`/`LEAD`, два способа расчёта |
| [`README_LR4.md`](README_LR4.md) | Пояснение к работе |
| [`../lab03/README_LR3.md`](../lab03/README_LR3.md) | Предыдущая работа — соединения и представления |
| [`../lab05/README_LR5.md`](../lab05/README_LR5.md) | Следующая работа — транзакции, функции и триггеры |
| [`../README.md`](../README.md) | Оглавление проекта |

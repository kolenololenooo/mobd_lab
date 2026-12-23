# Лабораторная работа №6. JSONB, индексы, `EXPLAIN ANALYZE` и стоимость записи

> [К оглавлению](../README.md) · Предыдущая: [ЛР5](../lab05/README_LR5.md) · Следующая: [ЛР7](../lab07/README_LR7.md)

Шестая работа добавляет к товарам слабоструктурированные характеристики
в формате JSONB, учит читать план запроса через `EXPLAIN (ANALYZE, BUFFERS)`,
сравнивает выполнение до и после создания индексов и измеряет, во что обходятся
индексы при массовой вставке.

## Постановка задачи

| № | Пункт ТЗ | Что проверяется | Место в `lab6.sql` |
|---:|---|---|---|
| 1 | Добавить JSONB-характеристики товаров | Колонка `specs JSONB`, заполненная по группам каталога | Раздел 0 |
| 2 | Извлечение полей и вложенных значений | Операторы `->`, `->>`, `#>`, `#>>` | Разделы 2.1–2.2 |
| 3 | Фильтрация JSONB | `@>` для вложенных объектов, `?` для ключа верхнего уровня | Разделы 2.3–2.5 |
| 4 | Планы запросов до индексов | Четыре запроса, `Seq Scan` | Раздел 3 |
| 5 | Создание индексов | Два B-tree и два индексных решения для JSONB и внешних ключей | Раздел 4 |
| 6 | Планы запросов после индексов | `Index Scan`, `Bitmap Heap Scan`, `BitmapAnd` с GIN | Раздел 6 |
| 7 | Размеры таблиц и индексов | `pg_relation_size`, `pg_total_relation_size` | Раздел 7 |
| 8 | Стоимость индексов при вставке | 40 000 строк без индексов и с двумя индексами | Раздел 8 |
| 9 | Повторный запуск | Индексы и колонка пересоздаются, `bench_*` пересобираются | Начало скрипта |

## Цель работы

Понять, как PostgreSQL хранит и индексирует JSONB, научиться читать план
выполнения запроса и оценивать компромисс между ускорением чтения и замедлением
записи при добавлении индексов.

## Запуск

Скрипт выполняется в базе `marketplace_v2` после работ №1–5. Команда запускается
из корня проекта `лабы 2`:

```bash
psql -U postgres -d marketplace_v2 -v ON_ERROR_STOP=1 -f lab06/lab6.sql
```

Порядок выполнения:

1. [`../lab01/lab1.sql`](../lab01/lab1.sql) — схема;
2. [`../lab02/lab2.sql`](../lab02/lab2.sql) — наполнение;
3. [`../lab03/lab3.sql`](../lab03/lab3.sql) — отчёты;
4. [`../lab04/lab4.sql`](../lab04/lab4.sql) — перераспределение товаров и дат;
5. [`../lab05/lab5.sql`](../lab05/lab5.sql) — функции, триггеры, рейтинг;
6. `lab06/lab6.sql` — JSONB, индексы и планы.

В начале скрипта выполняется `SET jit = off;`: так из планов убирается
компиляция JIT, и время первого выполнения не искажается накладными расходами
на неё.

## Ход выполнения

### 0. Подготовка: JSONB и удаление старых индексов

Сначала индексы, созданные прошлым запуском, удаляются:

```sql
DROP INDEX IF EXISTS ix_goods_specs_gin;
DROP INDEX IF EXISTS ix_feedback_good;
DROP INDEX IF EXISTS ix_purchase_items_good;
DROP INDEX IF EXISTS ix_goods_group_price;

ALTER TABLE goods
    ADD COLUMN IF NOT EXISTS specs JSONB;
```

Затем `specs` заполняется для всех 1500 товаров. Набор ключей зависит от группы
каталога:

| Группа | Ключи JSONB |
|---|---|
| Смартфоны (`group_id = 5`) | `brand`, `screen_in`, `storage_gb`, `color`, вложенный объект `size` (`width_mm`, `height_mm`), `warranty_months` |
| Ноутбуки (`group_id = 6`) | `brand`, `ram_gb`, `cpu`, `screen_in`, `color`, `warranty_months` |
| Книги и хобби, Художественная литература (`group_id IN (3, 10)`) | `author`, `pages`, `year`, `cover` |
| Настольные игры (`group_id = 11`) | `players_min`, `age_from`, `color` |
| Остальные группы | `color`, `weight_g`, `material` |

Значения строятся выражениями `jsonb_build_object(...)` от `good_id`, поэтому
набор воспроизводим и после перераспределения групп из работы №4 группы 5, 6,
3, 10 и 11 содержат именно те категории товаров, для которых заданы схемы.
Ключ `author` есть ровно у 250 товаров (125 в «Книгах и хобби» + 125
в «Художественной литературе»), вложенный объект `size` — у 125 смартфонов.

### 1. Запросы к JSONB

**Извлечение полей.** Оператор `->>` возвращает текст (`TEXT`), оператор `->` —
JSONB-значение:

```sql
SELECT
    good_id, good_name,
    specs ->> 'brand'                 AS brand,
    specs -> 'screen_in'              AS screen_in_json,
    (specs ->> 'storage_gb')::INTEGER AS storage_gb,
    specs ->> 'color'                 AS color
FROM goods
WHERE group_id = 5
ORDER BY good_id
LIMIT 10;
```

| `good_id` | `good_name` | `brand` | `screen_in_json` | `storage_gb` | `color` |
|---:|---|---|---|---|---|
| 5 | Позиция 5 | Kite | 6.6 | 128 | black |
| 16 | Модель 16 | Aurora | 6.1 | 64 | white |
| 27 | Изделие 27 | Orbit | 6.4 | 512 | blue |
| 38 | Комплект 38 | Nova | 6.7 | 256 | green |
| 49 | Набор 49 | Kite | 6.2 | 128 | red |
| 72 | Изделие 72 | Aurora | 6.1 | 64 | blue |
| 83 | Комплект 83 | Orbit | 6.4 | 512 | green |
| 94 | Набор 94 | Nova | 6.7 | 256 | red |
| 105 | Позиция 105 | Kite | 6.2 | 128 | black |
| 116 | Модель 116 | Aurora | 6.5 | 64 | white |

Текст из `->>` при необходимости приводится к числу явным `::INTEGER`, тогда как
`->` оставляет значение в формате JSONB (например, число `6.6`).

**Вложенный путь.** Операторы `#>` и `#>>` принимают массив пути:

```sql
SELECT good_id, good_name,
       specs #>> '{size,width_mm}'  AS width_mm,
       specs #>> '{size,height_mm}' AS height_mm
FROM goods
WHERE group_id = 5
ORDER BY good_id
LIMIT 10;
```

Первые строки: товар 5 — 75 / 150 мм, товар 16 — 86 / 161, товар 27 — 79 / 147,
товар 38 — 72 / 158, товар 49 — 83 / 169.

**Фильтрация оператором `@>`:**

```sql
SELECT good_id, good_name, specs ->> 'brand' AS brand, specs ->> 'color' AS color
FROM goods
WHERE group_id = 5
  AND specs @> '{"color": "black"}'
ORDER BY good_id
LIMIT 15;
```

В группе «Смартфоны» 125 товаров; цвет определяется как
`(ARRAY['black','white','blue','green','red'])[good_id % 5 + 1]`, поэтому
чёрными оказываются 25 товаров. Первые 15: 5, 105, 160, 260, 315, 360, 415, 470,
515, 570, 625, 670, 725, 825, 880 («Позиция 5» — Kite, «Позиция 105» — Kite,
«Позиция 160» — Aurora и т. д.).

**Наличие ключа верхнего уровня:**

```sql
SELECT COUNT(*) AS goods_with_author FROM goods WHERE specs ? 'author';
```

Результат — 250 товаров.

**Вложенный фрагмент JSONB:** ищутся смартфоны с шириной 85 мм:

```sql
SELECT good_id, good_name, specs #>> '{size,width_mm}' AS width_mm
FROM goods
WHERE group_id = 5
  AND specs @> '{"size": {"width_mm": 85}}'
ORDER BY good_id;
```

`width_mm = 70 + (good_id % 18)`, поэтому подходят товары с остатком 15:
105, 249, 393, 537, 681, 825, 969, 1113, 1257, 1401 — всего 10 строк.

### 2. Планы до создания индексов

Сначала фиксируются объёмы: `goods` — 1500 строк, `purchase_items` — 3603,
`feedback` — 600. Затем выполняются четыре запроса с
`EXPLAIN (ANALYZE, BUFFERS)`.

| Запрос | Условие | План до индексов | Строк | Время выполнения | Удалено фильтром |
|---|---|---|---:|---:|---:|
| Q1 | `goods`: `group_id = 6 AND unit_price < 5000` | `Seq Scan on goods` | 14 | 0.319 мс | 1486 |
| Q2 | `purchase_items`: `good_id = 78` | `Seq Scan on purchase_items` | 4 | 0.289 мс | 3599 |
| Q3 | `feedback`: `good_id = 250` | `Seq Scan on feedback` | 1 | 0.107 мс | 599 |
| Q4 | `goods`: `group_id = 5 AND specs @> '{"color": "black"}'` | `Seq Scan on goods` | 25 | 0.419 мс | 1475 |

Во всех четырёх случаях PostgreSQL читает всю таблицу: подходящих строк мало
(от 1 до 25), а индексов нет. Q4 к тому же проверяет условие JSONB построчно.

### 3. Создание индексов

```sql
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
```

- `ix_goods_group_price` — составной B-tree по `(group_id, unit_price)`.
  Он подходит и для условия `group_id = 6 AND unit_price < 5000`, и для
  фильтра по одной группе в Q4.
- `ix_purchase_items_good` и `ix_feedback_good` — B-tree по столбцу внешнего
  ключа; ускоряют поиск позиций и отзывов конкретного товара.
- `ix_goods_specs_gin` — GIN-индекс по JSONB. Он индексирует вхождения ключей
  и значений, поэтому поддерживает операторы `@>`, `?` и подобные.
- `ANALYZE` обновляет статистику планировщика, чтобы он увидел новые индексы
  и корректно оценил их стоимость.

### 4. Планы после создания индексов

| Запрос | План после индексов | Строк | Время выполнения | Буферы |
|---|---|---:|---:|---|
| Q1 | `Bitmap Heap Scan` + `Bitmap Index Scan on ix_goods_group_price` | 14 | 0.144 мс | hit=17 read=2 |
| Q2 | `Bitmap Heap Scan` + `Bitmap Index Scan on ix_purchase_items_good` | 4 | 0.062 мс | hit=4 read=2 |
| Q3 | `Index Scan using ix_feedback_good` | 1 | 0.046 мс | hit=1 read=2 |
| Q4 | `Bitmap Heap Scan` + `BitmapAnd(ix_goods_group_price, ix_goods_specs_gin)` | 25 | 0.236 мс | hit=31 |

Как читать эти планы:

- **Q1.** `Index Cond: ((group_id = 6) AND (unit_price < '5000'::numeric))` —
  обе части условия отработали по составному индексу. `Bitmap Index Scan`
  находит номера страниц, `Bitmap Heap Scan` читает их («Heap Blocks: exact=14»).
  Время выполнения снизилось с 0.319 до 0.144 мс.
- **Q2.** Вместо 3599 отброшенных строк индекс сразу находит 4 нужные;
  0.289 → 0.062 мс.
- **Q3.** Единственная строка найдена обычным `Index Scan` за 0.046 мс
  (было 0.107 мс).
- **Q4.** Условие состоит из двух частей, и планировщик использует два индекса:
  `ix_goods_group_price` даёт 125 товаров группы 5, `ix_goods_specs_gin` — 288
  товаров с чёрным цветом (по всем группам), `BitmapAnd` пересекает множества
  и оставляет 25 строк. Время 0.419 → 0.236 мс.

Планирование после индексов занимает больше времени (например, у Q1 —
0.634 мс против 0.120 мс до индексов), а на таких маленьких таблицах выигрыш
во времени выполнения невелик. Индексы раскрываются на больших объёмах;
здесь важно увидеть смену стратегии доступа.

### 5. Размеры таблиц и индексов

```sql
SELECT 'goods (с индексами)' AS object_name, pg_size_pretty(pg_total_relation_size('goods')) AS size
UNION ALL ...
```

| Объект | Размер |
|---|---:|
| `goods` (с индексами) | 840 kB |
| `purchase_items` (с индексами) | 480 kB |
| `feedback` (с индексами) | 192 kB |
| `ix_goods_group_price` | 72 kB |
| `ix_purchase_items_good` | 64 kB |
| `ix_feedback_good` | 32 kB |
| `ix_goods_specs_gin` | 104 kB |

GIN-индекс по JSONB (`104 kB`) больше любого из B-tree на сопоставимой таблице:
он хранит вхождения ключей и значений, а не просто упорядоченные ссылки
на строки. Для 1500 товаров это приемлемо, но на миллионах строк вклад GIN
становится заметным.

### 6. Стоимость индексов при массовой вставке

Создаются две одинаковые таблицы `bench_plain` и `bench_indexed` с четырьмя
столбцами (`id`, `category`, `price`, `label`). На `bench_indexed` дополнительно
строятся два индекса:

```sql
CREATE INDEX ix_bench_indexed_category ON bench_indexed (category);
CREATE INDEX ix_bench_indexed_price    ON bench_indexed (price);
```

`DO`-блок замеряет `clock_timestamp()` вокруг двух вставок по 40 000 строк:

```sql
INSERT INTO bench_plain (id, category, price, label)
SELECT g, (g % 12) + 1, ROUND((1500 + random() * 28500)::numeric, 2), 'Метка ' || g
FROM generate_series(1, 40000) AS g;
-- аналогично для bench_indexed
```

Результат на тестовом запуске:

| Таблица | Индексов | Строк | Время вставки |
|---|---:|---:|---:|
| `bench_plain` | 0 | 40 000 | 130.25 мс |
| `bench_indexed` | 2 | 40 000 | 422.75 мс |
| Замедление | | | ×3.25 |

Каждая вставляемая строка требует обновления обоих B-tree-индексов, поэтому
запись замедлилась более чем втрое. Это плата за ускорение поиска: индексы
выгодны, когда таблицу много читают и относительно редко изменяют.

## Полученные результаты

| Показатель | Значение |
|---|---|
| Товаров с JSONB-характеристиками | 1500 |
| Товаров с ключом `author` | 250 |
| Чёрных смартфонов (`@> '{"color":"black"}'`) | 25 |
| Смартфонов с `width_mm = 85` | 10 |
| Индексов создано | 4 |
| Q1 (`goods`, группа 6, цена < 5000) | 0.319 → 0.144 мс, `Seq Scan` → `Bitmap Heap Scan` |
| Q2 (`purchase_items`, товар 78) | 0.289 → 0.062 мс |
| Q3 (`feedback`, товар 250) | 0.107 → 0.046 мс |
| Q4 (чёрные смартфоны) | 0.419 → 0.236 мс, `Seq Scan` → `BitmapAnd` |
| Размер `goods` с индексами | 840 kB |
| Размер `ix_goods_specs_gin` | 104 kB |
| Вставка 40 000 строк | 130.25 мс без индексов, 422.75 мс с двумя индексами (×3.25) |

## Самопроверка

Проверка колонки и индексов:

```sql
SELECT column_name, data_type, is_nullable
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name = 'goods'
  AND column_name = 'specs';

SELECT indexname
FROM pg_indexes
WHERE schemaname = 'public'
  AND indexname IN ('ix_goods_group_price', 'ix_purchase_items_good',
                    'ix_feedback_good', 'ix_goods_specs_gin')
ORDER BY indexname;
```

Ожидаются колонка `specs` типа `jsonb` и 4 индекса.

Проверка содержимого JSONB:

```sql
SELECT
    (SELECT COUNT(*) FROM goods WHERE specs IS NOT NULL)               AS goods_with_specs,
    (SELECT COUNT(*) FROM goods WHERE specs ? 'author')                AS goods_with_author,
    (SELECT COUNT(*) FROM goods WHERE group_id = 5
       AND specs @> '{"color": "black"}')                              AS black_smartphones,
    (SELECT COUNT(*) FROM goods WHERE group_id = 5
       AND specs @> '{"size": {"width_mm": 85}}')                      AS width_85,
    (SELECT COUNT(*) FROM goods WHERE group_id = 5
       AND specs ->> 'brand' = 'Kite')                                 AS kite_smartphones;
```

Ожидается: 1500, 250, 25, 10 и 32 соответственно (марка `Kite` достаётся
смартфонам с `good_id % 4 = 1`).

Проверка, что индексы действительно используются:

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT good_id, good_name, specs ->> 'color' AS color
FROM goods
WHERE group_id = 5
  AND specs @> '{"color": "black"}';
```

В плане должны присутствовать `BitmapAnd`, `Bitmap Index Scan on
ix_goods_group_price` и `Bitmap Index Scan on ix_goods_specs_gin`
(после `ANALYZE`; на очень маленькой таблице планировщик вправе выбрать
`Seq Scan`, если сочтёт его дешевле — тогда стоит проверить условие
с `SET enable_seqscan = off;`).

Проверка бенчмарка:

```sql
SELECT
    (SELECT COUNT(*) FROM bench_plain)   AS bench_plain_rows,
    (SELECT COUNT(*) FROM bench_indexed) AS bench_indexed_rows;
```

Ожидается по 40 000 строк.

## Замечания и границы применимости

- Время выполнения и планирования из `EXPLAIN ANALYZE`, а также миллисекунды
  бенчмарка зависят от железа, загрузки сервера, кеша и `autovacuum`. Абсолютные
  числа при повторном запуске могут отличаться; устойчивы выводы о смене плана
  (`Seq Scan` → индексный доступ) и о кратном замедлении вставки с индексами.
- `bench_plain` и `bench_indexed` остаются в базе после выполнения скрипта.
  Они не входят в предметную схему; при повторном запуске скрипт пересоздаёт
  их (`DROP TABLE IF EXISTS`). При желании их можно удалить вручную.
- Колонка `specs` не имеет ограничений и допускает `NULL`; для товаров, которых
  нет в перечисленных группах, набор ключей другой. Это осознанная
  слабоструктурированная часть схемы, демонстрирующая JSONB; строгие поля
  вроде цены и остатка остаются в обычных столбцах.
- При повторном выполнении `lab2.sql` таблицы очищаются, а колонка `specs`
  остаётся, но заполняется заново только разделом 0 этой работы. Поэтому после
  отката к работе №2 нужно снова выполнить `lab4.sql`, `lab5.sql`, а затем
  `lab6.sql`.
- GIN-индекс поддерживает не все операторы JSONB; для демонстрируемых `@>` и `?`
  он подходит, а, например, для `->>` (извлечение значения в текст) индекс
  не строится на выражении без отдельного функционального индекса.
- Результат `EXPLAIN` до индексов снимается после `DROP INDEX IF EXISTS`
  в начале скрипта, поэтому каждый запуск действительно начинается
  с состояния «без индексов».

## Состав папки

| Файл | Что содержит |
|---|---|
| [`lab6.sql`](lab6.sql) | JSONB-характеристики, запросы, `EXPLAIN`, индексы, размеры, бенчмарк вставки |
| [`README_LR6.md`](README_LR6.md) | Пояснение к работе |
| [`../lab05/README_LR5.md`](../lab05/README_LR5.md) | Предыдущая работа — функции и триггеры |
| [`../lab07/README_LR7.md`](../lab07/README_LR7.md) | Следующая работа — итоговая сборка проекта |
| [`../README.md`](../README.md) | Оглавление проекта |

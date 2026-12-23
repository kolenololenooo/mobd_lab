# Лабораторная работа №7. Итоговая сборка маркетплейса

> [К оглавлению](../README.md) · Предыдущая: [ЛР6](../lab06/README_LR6.md)

Седьмая работа собирает результаты лабораторных №1–6 в один самодостаточный
скрипт. Он создаёт в пустой базе `marketplace_v2_final` схему из 14 таблиц,
наполняет её согласованными данными, добавляет функции, триггеры, представления,
материализованную витрину и индексы, а затем выполняет аналитические запросы
и контроль целостности. Скрипт можно запускать повторно: в начале он полностью
удаляет свои объекты.

## Постановка задачи

| № | Пункт ТЗ | Что проверяется | Место в `lab7.sql` |
|---:|---|---|---|
| 1 | Развернуть схему в 3НФ с нуля | 14 таблиц, все ограничения именованы | Раздел 1 |
| 2 | Загрузить согласованные данные | 1500 товаров, 1200 заказов на 150 днях, 600 отзывов, JSONB, рейтинги | Раздел 2 |
| 3 | Перенести серверную логику | `create_purchase`, `merchant_revenue`, два триггера | Раздел 3 |
| 4 | Продемонстрировать транзакции и триггеры | `COMMIT`, `ROLLBACK`, атомарность, аудит цены, пересчёт рейтинга | Раздел 4 |
| 5 | Создать представления и витрину | `v_group_stats`, `v_merchant_revenue`, `v_goods_without_feedback`, `mv_group_sales` | Раздел 5 |
| 6 | Создать индексы и снять планы | 5 индексов, `EXPLAIN` до и после, размеры объектов | Раздел 6 |
| 7 | Выполнить аналитические запросы | 14 блоков: соединения, агрегаты, подзапросы, CTE, окна, JSONB, витрины | Раздел 7 |
| 8 | Проверить целостность | Рейтинги, суммы счетов, отрицательные остатки, количество ограничений и строк | Раздел 8 |
| 9 | Обеспечить повторный запуск | `DROP ... IF EXISTS` в начале, без ошибок на заполненной базе | Раздел 0 |

## Цель работы

Получить законченный учебный проект «маркетплейс» в одной базе: от DDL и данных
до аналитики, материализованной витрины и контроля качества данных, а также
убедиться, что итоговый скрипт воспроизводит все результаты предыдущих работ.

## Запуск

В отличие от работ №1–6, итоговая сборка не требует применять предыдущие
скрипты: она создаёт всё сама. Нужна только пустая база. Команда выполняется
из корня проекта `лабы 2`:

```bash
createdb marketplace_v2_final
psql -U postgres -d marketplace_v2_final -v ON_ERROR_STOP=1 -f lab07/lab7.sql
```

При первом запуске `psql` может вывести замечания вида «отношение не существует,
пропускается» — это нормальная работа `DROP ... IF EXISTS` в разделе 0.
Повторный запуск того же файла в той же базе также завершается без ошибок:
скрипт удаляет свои таблицы, функции, представления и материализованную витрину,
затем создаёт их заново.

## Ход выполнения

### 0. Полная очистка объектов

```sql
ROLLBACK;

DROP MATERIALIZED VIEW IF EXISTS mv_group_sales CASCADE;
DROP VIEW IF EXISTS v_merchant_revenue CASCADE;
DROP VIEW IF EXISTS v_goods_without_feedback CASCADE;
DROP VIEW IF EXISTS v_group_stats CASCADE;

DROP TABLE IF EXISTS price_log CASCADE;
DROP TABLE IF EXISTS shipments CASCADE;
-- ... остальные 12 таблиц ...
DROP TABLE IF EXISTS accounts CASCADE;

DROP FUNCTION IF EXISTS create_purchase(BIGINT, BIGINT, BIGINT[], INTEGER[]) CASCADE;
DROP FUNCTION IF EXISTS merchant_revenue(BIGINT, DATE, DATE) CASCADE;
DROP FUNCTION IF EXISTS fn_log_price_change() CASCADE;
DROP FUNCTION IF EXISTS fn_recalc_good_rating() CASCADE;
```

Представления и витрина удаляются раньше таблиц, таблицы — в порядке,
обратном зависимостям, функции — последними. `ROLLBACK` в начале закрывает
незавершённую транзакцию.

### 1. Схема из 14 таблиц

Схема повторяет работу №1 и дополнения работы №5:

- 13 таблиц из лабораторной №1: `accounts`, `merchants`, `catalog_groups`,
  `goods`, `stock_balances`, `baskets`, `basket_items`, `delivery_addresses`,
  `purchases`, `purchase_items`, `invoices`, `feedback`, `shipments`;
- таблица `price_log` — журнал изменения цен с внешним ключом на `goods`
  (`ON DELETE CASCADE`) и проверкой положительности цен до и после изменения;
- в `goods` добавлены столбцы `rating NUMERIC(3,2) NOT NULL DEFAULT 0`
  с `CHECK (rating BETWEEN 0 AND 5)` и `specs JSONB`.

Все ограничения именованы:

| Тип | Количество | Примеры |
|---|---:|---|
| `PRIMARY KEY` (`pk_*`) | 14 | `pk_accounts`, `pk_goods`, `pk_purchase_items`, `pk_price_log` |
| `FOREIGN KEY` (`fk_*`) | 19 | `fk_goods_group`, `fk_purchases_address`, `fk_price_log_good` |
| `UNIQUE` (`uq_*`) | 8 | `uq_accounts_login`, `uq_feedback_account_good`, `uq_shipments_track` |
| `CHECK` (`ck_*`) | 15 | `ck_goods_price`, `ck_goods_rating`, `ck_feedback_stars`, `ck_price_log_prices` |
| **Всего** | **56** | |

Связи и правила `ON DELETE` соответствуют лабораторной №1: справочники и
история защищены `RESTRICT`, зависимые корзины, счета, отгрузки и отзывы
удаляются по `CASCADE`, ссылки `purchases.address_id` и `shipments.address_id`
становятся `NULL`. Для всех ключей указано `ON UPDATE CASCADE`.

### 2. Согласованное наполнение

Данные загружаются одной транзакцией `BEGIN ... COMMIT` после `SELECT setseed(0.42)`.
По сравнению с работой №2 наполнение сразу учитывает изменения работ №4–6:

| Таблица | Строк | Особенности наполнения |
|---|---:|---|
| `accounts` | 120 | логины `buyer001`…`buyer120` |
| `merchants` | 12 | «Магазин 01»…«Магазин 12», владельцы — аккаунты 1–12 |
| `catalog_groups` | 12 | 4 корня + 8 подгрупп, явные идентификаторы, `setval(..., 12, TRUE)` |
| `goods` | 1500 | 125 товаров в каждой группе; `group_id = ((((g-1)/12) + ((g-1)%12)) % 12) + 1`; рейтинг и `specs` заполняются после вставки |
| `stock_balances` | 1500 | остаток 25–80 |
| `baskets` / `basket_items` | 120 / 360 | по корзине на аккаунт, по 3 позиции |
| `delivery_addresses` | 120 | по адресу на аккаунт |
| `purchases` | 1200 | сразу разнесены по 150 дням: `date_trunc('day', now()) - (g % 150) дней + (g % 9) часов`; статусы по `g % 6` |
| `purchase_items` | 3600 | по 3 позиции на заказ, цена — текущая `unit_price` |
| `invoices` | 1200 | по счёту на заказ; `settled_at = created_at + 3 часа` для оплаченных |
| `shipments` | 1200 | по отгрузке на заказ |
| `feedback` | 600 | по отзыву на товары 1–600, оценка `(g % 5) + 1` |
| `price_log` | 0 / 1 | изначально пуст, одну запись создаёт демонстрация в разделе 4 |

После вставки товаров выполняются два `UPDATE`:

- `specs` — JSONB-характеристики по группам (телефоны, ноутбуки, книги,
  настольные игры, остальные товары), как в лабораторной №6;
- `rating` — первичный расчёт рейтинга как `COALESCE(ROUND(AVG(stars), 2), 0)`
  по существующим отзывам, как в лабораторной №5.

Опорные запросы после `COMMIT` подтверждают: 1500 товаров, 1200 заказов,
3600 позиций, 600 отзывов; 1200 заказов лежат на 150 разных датах.

### 3. Функции и триггеры

В разделе 3 заново создаются четыре функции и два триггера:

| Объект | Назначение |
|---|---|
| `create_purchase(account, address, good_ids[], qtys[])` | Атомарное оформление заказа: проверки, блокировка остатков `FOR UPDATE`, вставка заказа, позиций, счёта, списание остатков |
| `merchant_revenue(merchant, from, to)` | Выручка магазина за период по заказам `paid`, `sent`, `completed`; проверки периода и существования магазина |
| `fn_log_price_change()` + `trg_goods_price_audit` | `AFTER UPDATE OF unit_price ON goods`: запись в `price_log`, если цена изменилась |
| `fn_recalc_good_rating()` + `trg_feedback_rating` | `AFTER INSERT OR UPDATE OF stars OR DELETE ON feedback`: пересчёт `goods.rating` по всем отзывам товара |

Реализация совпадает с лабораторной №5: `create_purchase` сначала проверяет
все позиции и блокирует строки склада, затем создаёт заказ `created`, позиции
с фиксированной ценой и счёт `waiting`; `merchant_revenue` выводит уведомление
с суммой и числом заказов.

### 4. Демонстрация транзакций и триггеров

Сценарий повторяет работу №5 на тех же исходных данных:

| Шаг | Результат |
|---|---|
| Остаток товара 1 до транзакции | 44 |
| Заказ 1201 (`paid`, товар 1 × 2) через `BEGIN ... COMMIT` | создан; остаток товара 1 стал 42; счёт 45 347.86 руб., `settled` |
| Остаток товара 2 до отката | 62 |
| Списание 5 шт. товара 2 и ошибка `ck_goods_price` при цене −10 | ошибка перехвачена; после `ROLLBACK` остаток снова 62 |
| `create_purchase(2, 2, ARRAY[1,2], ARRAY[2,3])` | заказ 1202; остатки товаров 1 и 2: 40 и 59 |
| Позиции заказа 1202 | (товар 1, 2 шт., 22 673.93), (товар 2, 3 шт., 11 830.41) |
| `create_purchase(3, 3, ARRAY[1,2], ARRAY[1,999999])` | «Недостаточно товара 2 на складе: доступно 59, запрошено 999999»; заказов до/после 1202/1202, остаток товара 1: 40/40 |
| `merchant_revenue(1, current_date - 150, current_date)` | 5 121 435.70 руб., 101 заказ (100 распределённых + заказ 1201) |
| `UPDATE goods SET unit_price = unit_price + 1000 WHERE good_id = 3` | в `price_log` строка: товар 3, 28 193.24 → 29 193.24, `logged_by = postgres` |
| Переименование товара 3 | «Комплект 3 (акция)»; новых записей в `price_log` нет |
| Отзывы на товар 1500: +5, +3, оценка 3 → 4, удаление обоих | рейтинг 0.00 → 5.00 → 4.00 → 4.50 → 0.00 |

После демонстраций в таблицах: 1202 заказа, 3603 позиции, 1202 счёта,
600 отзывов и 1 запись в `price_log`.

### 5. Представления и материализованная витрина

Создаются три обычных представления:

- **`v_group_stats`** — по каждой группе каталога: `goods_count`, `avg_price`,
  `min_price`, `max_price`, **`avg_rating`** и `total_on_hand`. Средний рейтинг
  считается как `ROUND(AVG(NULLIF(g.rating, 0)), 2)`: товары без отзывов
  (`rating = 0`) не занижают среднюю оценку группы. Если бы все товары группы
  не имели отзывов, получился бы `NULL`.
- **`v_merchant_revenue`** — выручка только по выполненным заказам
  (`p.state = 'completed'` в условии `LEFT JOIN`), с защитой
  `CASE WHEN p.purchase_id IS NOT NULL` и отдельным подсчётом числа выполненных
  заказов и товаров в них. Как и в работе №3, магазины без выполненных заказов
  остаются в отчёте с нулём.
- **`v_goods_without_feedback`** — товары без отзывов с названием группы
  и магазина (900 строк).

Дополнительно создаётся **материализованная витрина** `mv_group_sales`:

```sql
CREATE MATERIALIZED VIEW mv_group_sales AS
SELECT
    c.group_id, c.group_name,
    COUNT(DISTINCT g.good_id)     AS goods_count,
    COUNT(DISTINCT p.purchase_id) AS orders_count,
    COALESCE(SUM(
        CASE WHEN p.purchase_id IS NOT NULL
             THEN pi.qty * pi.price_at_purchase ELSE 0 END
    ), 0) AS revenue
FROM catalog_groups AS c
LEFT JOIN goods          AS g  ON g.group_id = c.group_id
LEFT JOIN purchase_items AS pi ON pi.good_id = g.good_id
LEFT JOIN purchases      AS p  ON p.purchase_id = pi.purchase_id
                               AND p.state IN ('paid', 'sent', 'completed')
GROUP BY c.group_id, c.group_name;

CREATE UNIQUE INDEX uq_mv_group_sales_group ON mv_group_sales (group_id);

REFRESH MATERIALIZED VIEW CONCURRENTLY mv_group_sales;
```

В отличие от представлений, витрина физически хранит результат запроса.
Условие `p.state IN (...)` стоит в `ON`, а защитный `CASE WHEN p.purchase_id IS NOT NULL`
не даёт потерять группы без продаж. Уникальный индекс по `group_id` обязателен
для `REFRESH MATERIALIZED VIEW CONCURRENTLY`: конкурентное обновление не блокирует
читателей витрины. В конце раздела 7 витрина обновляется ещё раз.

### 6. Индексы, планы и размеры

Планы снимаются до создания индексов:

| Запрос | План до индексов | Время |
|---|---|---:|
| `goods`: `group_id = 6 AND unit_price < 5000` | `Seq Scan on goods` | 0.614 мс |
| `goods`: `group_id = 5 AND specs @> '{"color": "black"}'` | `Seq Scan on goods` | 0.958 мс |

Затем создаются пять индексов:

```sql
CREATE INDEX ix_goods_group_price        ON goods (group_id, unit_price);
CREATE INDEX ix_goods_specs_gin          ON goods USING GIN (specs);
CREATE INDEX ix_purchase_items_good      ON purchase_items (good_id);
CREATE INDEX ix_feedback_good            ON feedback (good_id);
CREATE INDEX ix_purchases_state_created  ON purchases (state, created_at);
```

и выполняется `ANALYZE` по четырём таблицам. После этого:

| Запрос | План после индексов | Время |
|---|---|---:|
| `goods`: группа 6, цена < 5000 | `Bitmap Heap Scan` + `Bitmap Index Scan on ix_goods_group_price` | 0.155 мс |
| чёрные смартфоны | `Bitmap Heap Scan` + `BitmapAnd(ix_goods_group_price, ix_goods_specs_gin)` | 0.181 мс |

Индекс `ix_purchases_state_created` в этой работе напрямую в планах не
проверяется, но он поддерживает будущие отчёты по статусам и датам заказов
(например, выручку за период из `merchant_revenue`).

Размеры объектов:

| Объект | Размер |
|---|---:|
| `goods` (с индексами) | 1192 kB |
| `purchase_items` (с индексами) | 472 kB |
| `feedback` (с индексами) | 192 kB |
| `ix_goods_group_price` | 72 kB |
| `ix_goods_specs_gin` | 104 kB |
| `ix_purchase_items_good` | 64 kB |
| `ix_feedback_good` | 32 kB |
| `ix_purchases_state_created` | 48 kB |
| `mv_group_sales` | 40 kB |

### 7. Аналитические запросы

Раздел 7 повторяет и объединяет аналитику работ №3–6. Ниже — ключевые
результаты на итоговых данных.

**7.1. `INNER JOIN` четырёх таблиц.** Первые строки: товар 1 «Модель 1»,
22 673.93, «Электроника», «Магазин 01», остаток 40; товар 2 «Изделие 2»,
11 830.41, «Дом и кухня», «Магазин 02», остаток 59; товар 3 «Комплект 3 (акция)»,
29 193.24, «Книги и хобби», «Магазин 03», остаток 62. Видны следы
демонстраций: цена и название товара 3 изменены, остатки товаров 1 и 2
уменьшены заказами 1201 и 1202.

**7.2. Товары без отзывов.** `goods_without_feedback = 900`.

**7.3. Агрегация по группам.** Во всех группах по 125 товаров:

| Группа | Средняя цена | Мин. | Макс. |
|---|---:|---:|---:|
| Освещение | 16 912.09 | 1988.54 | 29 951.56 |
| Дом и кухня | 16 854.28 | 1673.12 | 29 828.86 |
| Книги и хобби | 16 580.03 | 1771.37 | 29 990.95 |
| Смартфоны | 16 099.67 | 1783.89 | 29 868.14 |
| Ноутбуки | 15 999.14 | 1630.35 | 29 954.92 |
| Кухня | 15 725.71 | 1619.51 | 29 992.81 |
| Электроника | 15 567.32 | 1693.86 | 29 824.56 |
| Настольные игры | 15 526.34 | 1548.84 | 29 860.16 |
| Художественная литература | 15 495.08 | 1978.15 | 29 987.62 |
| Одежда и стиль | 15 480.19 | 1633.98 | 29 805.04 |
| Аудиотехника | 15 023.96 | 1673.03 | 29 898.05 |
| Верхняя одежда | 14 760.92 | 1729.20 | 29 786.38 |

**7.4. `HAVING`: выручка магазина свыше 5 млн руб.** (статусы `paid`, `sent`,
`completed`):

| Магазин | Заказов | Выручка, руб. |
|---|---:|---:|
| Магазин 10 | 200 | 8 829 930.24 |
| Магазин 04 | 200 | 8 361 461.04 |
| Магазин 02 | 200 | 6 239 555.60 |
| Магазин 08 | 200 | 5 711 439.60 |
| Магазин 07 | 100 | 5 265 074.88 |
| Магазин 01 | 101 | 5 121 435.70 |

У Магазина 01 на один заказ и на 45 347.86 руб. больше, чем было бы без
демонстрационного заказа 1201.

**7.5. Скалярный подзапрос.** Средняя цена каталога — 15 835.39 руб.
Первые строки: товар 595 «Позиция 595» (29 992.81), товар 668 «Комплект 668»
(29 990.95), товар 1182 «Изделие 1182» (29 988.35), товар 785 «Позиция 785»
(29 987.62), товар 994 «Набор 994» (29 958.71).

**7.6. Подзапрос с `IN`.** После перераспределения групп возвращаются все
12 магазинов: в группах «Смартфоны», «Кухня» и «Настольные игры» есть товары
каждого магазина.

**7.7. Коррелированный `EXISTS`.** Все 12 групп имеют товар дешевле 6000 руб.

**7.8. Рекурсивный CTE.** 12 строк: корневые группы 1–4 с уровнем 1 и по две
подгруппы у каждой с уровнем 2. Для каждой группы `goods_count = 125`.
Пример строки: `group_id = 9`, `level = 2`, `tree_view = "    Освещение"`,
`full_path = "Дом и кухня / Освещение"`.

**7.9. `ROW_NUMBER`, `RANK`, `DENSE_RANK`.** Демонстрация на значениях
250, 250, 180, 180, 90 даёт `row_number` 1–5, `rank` 1, 1, 3, 3, 5,
`dense_rank` 1, 1, 2, 2, 3. Рейтинг смартфонов: «Модель 116» — 1 (29 868.14),
«Набор 559» — 2 (29 815.61), «Комплект 293» — 3 (29 811.33), «Позиция 1390» — 4
(29 170.45), «Комплект 393» — 5 (29 008.69).

**7.10. Топ-3 товара в каждой группе.** 36 строк; по три строки на каждую
из 12 групп. Лидеры: «Аудиотехника» — «Модель 151» (29 898.05), «Верхняя одежда» —
«Изделие 1352» (29 786.38), «Дом и кухня» — «Изделие 1287» (29 828.86),
«Книги и хобби» — «Комплект 668» (29 990.95), «Кухня» — «Позиция 595» (29 992.81),
«Настольные игры» — «Комплект 1273» (29 860.16), «Ноутбуки» — «Комплект 903»
(29 954.92), «Одежда и стиль» — «Комплект 503» (29 805.04), «Освещение» —
«Изделие 142» (29 951.56), «Смартфоны» — «Модель 116» (29 868.14),
«Художественная литература» — «Позиция 785» (29 987.62), «Электроника» —
«Комплект 433» (29 824.56).

**7.11. Нарастающий итог, `LAG` и `LEAD`.** Выручка есть у 75 дней из 150
(напоминание: `150 % 6 = 0`). Первые 15 строк нарастающего итога:

| День | Выручка | Нарастающий итог |
|---|---:|---:|
| 2026-07-29 | 695 698.08 | 695 698.08 |
| 2026-07-31 | 395 450.64 | 1 091 148.72 |
| 2026-08-01 | 515 505.92 | 1 606 654.64 |
| … | … | … |
| 2026-08-25 | 714 175.52 | 10 532 680.44 |

В отчёте `LAG` / `LEAD` первая строка (2026-07-29) имеет пустые предыдущее
значение и прирост, у второй (2026-07-31): предыдущая выручка 695 698.08,
следующая 515 505.92, изменение −300 247.44 руб. (−43.16%).

**7.12. Доля магазина в выручке группы (пример для «Смартфонов»).** 12 строк,
выручка группы 4 550 872.80 руб.: лидер — Магазин 10 (752 957.28; 16.55%),
за ним Магазин 02 (660 070.72; 14.50%), Магазин 01 (521 020.56; 11.45%);
минимальная доля — у Магазина 12 (128 758.08; 2.83%).

**7.13. JSONB.** Извлечение полей: строка 1 — товар 5 «Позиция 5», Kite, black,
ширина 75 мм, 128 ГБ; строка 2 — товар 16 «Модель 16», Aurora, white, 86 мм,
64 ГБ; строка 10 — товар 116 «Модель 116», Aurora, white, 78 мм, 64 ГБ.
Чёрных смартфонов — 25 (показаны первые 15: 5, 105, 160, …, 880).
Товаров с ключом `author` — 250.

**7.14. Представления и витрина.**

- `v_group_stats` — 12 строк. Например: «Освещение» — 125 товаров, средняя
  цена 16 912.09, средний рейтинг 2.98, остаток 6545; «Дом и кухня» — 16 854.28,
  рейтинг 3.00, остаток 6726; «Ноутбуки» — 15 999.14, рейтинг 3.06, остаток 6287.
- `v_merchant_revenue` — топ-5 по выполненным заказам:

  | Магазин | Выполненных заказов | Выручка, руб. | Товаров |
  |---|---:|---:|---:|
  | Магазин 04 | 100 | 4 774 298.28 | 25 |
  | Магазин 10 | 100 | 3 851 100.72 | 25 |
  | Магазин 11 | 100 | 3 255 744.40 | 25 |
  | Магазин 05 | 100 | 2 790 025.68 | 25 |
  | Магазин 03 | 100 | 1 608 510.12 | 25 |

- `v_goods_without_feedback` — 900 строк.
- `mv_group_sales` — топ-5 групп по выручке (статусы `paid`, `sent`, `completed`):

  | Группа | Заказов | Выручка, руб. |
  |---|---:|---:|
  | Освещение | 148 | 5 037 108.68 |
  | Книги и хобби | 140 | 4 807 517.04 |
  | Электроника | 145 | 4 774 382.10 |
  | Ноутбуки | 144 | 4 746 992.04 |
  | Одежда и стиль | 136 | 4 588 687.76 |

После чтения витрины выполняется `REFRESH MATERIALIZED VIEW CONCURRENTLY mv_group_sales`,
подтверждающий, что витрину можно обновлять без блокировки чтения.

### 8. Контроль целостности и итоговые показатели

| Проверка | Результат |
|---|---:|
| `rating_mismatches` (рейтинг против отзывов) | 0 |
| `invoice_total_mismatches` (сумма счёта против позиций) | 0 |
| `negative_stock_rows` (отрицательные остатки) | 0 |
| `CHECK` / `FOREIGN KEY` / `PRIMARY KEY` / `UNIQUE` | 15 / 19 / 14 / 8 |
| Всего именованных ограничений | 56 |
| Таблиц в `public` | 14 |
| Представлений / материализованных витрин | 3 / 1 |
| Функций / триггеров | 4 / 2 |

Итоговые количества строк:

| Таблица | Строк | Таблица | Строк |
|---|---:|---|---:|
| `purchase_items` | 3603 | `accounts` | 120 |
| `goods` | 1500 | `baskets` | 120 |
| `stock_balances` | 1500 | `delivery_addresses` | 120 |
| `invoices` | 1202 | `catalog_groups` | 12 |
| `purchases` | 1202 | `merchants` | 12 |
| `shipments` | 1200 | `price_log` | 1 |
| `feedback` | 600 | | |
| `basket_items` | 360 | | |

## Самопроверка

Состав объектов схемы:

```sql
SELECT table_name
FROM information_schema.tables
WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
ORDER BY table_name;                           -- 14 строк

SELECT table_name
FROM information_schema.views
WHERE table_schema = 'public'
ORDER BY table_name;                           -- 3 представления

SELECT matviewname, ispopulated
FROM pg_matviews
WHERE schemaname = 'public';                   -- mv_group_sales, t
```

Ожидается 14 базовых таблиц (`accounts`, `basket_items`, `baskets`,
`catalog_groups`, `delivery_addresses`, `feedback`, `goods`, `invoices`,
`merchants`, `price_log`, `purchase_items`, `purchases`, `shipments`,
`stock_balances`), 3 представления (`v_goods_without_feedback`, `v_group_stats`,
`v_merchant_revenue`) и одна заполненная витрина `mv_group_sales`.

Подсчёт именованных ограничений:

```sql
SELECT constraint_type, COUNT(*) AS constraints_count
FROM information_schema.table_constraints
WHERE table_schema = 'public'
  AND constraint_name ~ '^(pk_|fk_|uq_|ck_)'
GROUP BY constraint_type
ORDER BY constraint_type;
```

Ожидается: `CHECK` — 15, `FOREIGN KEY` — 19, `PRIMARY KEY` — 14, `UNIQUE` — 8.
Без фильтра по имени `information_schema` покажет ограничения `NOT NULL` как
`CHECK`, поэтому фильтр по префиксу обязателен.

Проверка функций, триггеров и индексов:

```sql
SELECT routine_name
FROM information_schema.routines
WHERE routine_schema = 'public' AND routine_type = 'FUNCTION'
  AND routine_name IN ('create_purchase', 'merchant_revenue',
                       'fn_log_price_change', 'fn_recalc_good_rating')
ORDER BY routine_name;                         -- 4 строки

SELECT DISTINCT event_object_table AS table_name, trigger_name
FROM information_schema.triggers
WHERE trigger_schema = 'public'
  AND trigger_name IN ('trg_goods_price_audit', 'trg_feedback_rating')
ORDER BY trigger_name;                         -- 2 строки

SELECT indexname
FROM pg_indexes
WHERE schemaname = 'public'
  AND indexname IN ('ix_goods_group_price', 'ix_goods_specs_gin',
                    'ix_purchase_items_good', 'ix_feedback_good',
                    'ix_purchases_state_created', 'uq_mv_group_sales_group')
ORDER BY indexname;                            -- 6 строк
```

В запросе триггеров `DISTINCT` обязателен: `information_schema.triggers`
возвращает по строке на каждое событие, поэтому `trg_feedback_rating`
(`INSERT`, `UPDATE`, `DELETE`) даёт три строки, а `trg_goods_price_audit`
(`UPDATE`) — одну; после `DISTINCT` остаются две строки — по одной на триггер.

Проверка данных и инвариантов:

```sql
SELECT
    (SELECT COUNT(*) FROM goods)          AS goods_total,          -- 1500
    (SELECT COUNT(*) FROM purchases)      AS purchases_total,      -- 1202
    (SELECT COUNT(*) FROM purchase_items) AS purchase_items_total, -- 3603
    (SELECT COUNT(*) FROM feedback)       AS feedback_total,       -- 600
    (SELECT COUNT(*) FROM price_log)      AS price_log_rows,       -- 1
    (SELECT COUNT(*) FROM goods AS g
      WHERE g.rating IS DISTINCT FROM COALESCE(
          (SELECT ROUND(AVG(f.stars), 2) FROM feedback AS f
            WHERE f.good_id = g.good_id), 0)) AS rating_mismatches, -- 0
    (SELECT COUNT(*) FROM invoices AS i
      JOIN (SELECT purchase_id, SUM(qty * price_at_purchase) AS total
              FROM purchase_items GROUP BY purchase_id) AS t
        ON t.purchase_id = i.purchase_id
      WHERE i.total <> t.total)           AS invoice_total_mismatches, -- 0
    (SELECT COUNT(*) FROM stock_balances WHERE on_hand < 0) AS negative_stock_rows; -- 0
```

Проверка материализованной витрины против прямого запроса:

```sql
WITH direct AS (
    SELECT g.group_id,
           COALESCE(SUM(CASE WHEN p.purchase_id IS NOT NULL
                             THEN pi.qty * pi.price_at_purchase ELSE 0 END), 0) AS revenue
    FROM goods AS g
    LEFT JOIN purchase_items AS pi ON pi.good_id = g.good_id
    LEFT JOIN purchases AS p ON p.purchase_id = pi.purchase_id
                             AND p.state IN ('paid', 'sent', 'completed')
    GROUP BY g.group_id
)
SELECT COUNT(*) AS mismatches
FROM mv_group_sales AS m
JOIN direct AS d ON d.group_id = m.group_id
WHERE m.revenue <> d.revenue;
```

Ожидается 0. Проверка идемпотентности: повторный запуск

```bash
psql -U postgres -d marketplace_v2_final -v ON_ERROR_STOP=1 -f lab07/lab7.sql
```

завершается с кодом 0, а итоговые количества строк и значения проверок
остаются прежними: данные пересоздаются с тем же зерном `setseed(0.42)`,
а не накапливаются.

## Замечания и границы применимости

- Итоговый скрипт дублирует логику работ №1–6 в одном файле. Если правила
  в одной из предыдущих работ изменятся, их нужно синхронно поправить
  в `lab7.sql`; база `marketplace_v2` и база `marketplace_v2_final`
  независимы.
- Даты заказов и время оплаты в витрине и отчётах привязаны к `now()`:
  при запуске в другую дату 150-дневное окно сдвинется, а конкретные даты
  в отчётах изменятся. Суммы, доли и рейтинги от даты запуска не зависят.
- Время в планах `EXPLAIN` и размеры в килобайтах зависят от версии PostgreSQL,
  состояния статистики и оборудования; стабильны выводы о смене плана
  на индексный доступ и о порядке величин.
- Материализованная витрина хранит снимок данных: после изменения заказов
  её нужно обновлять командой `REFRESH MATERIALIZED VIEW CONCURRENTLY mv_group_sales`.
  Скрипт делает это дважды — при создании и после аналитических запросов.
  `CONCURRENTLY` требует уникального индекса (он создан) и не может выполняться
  внутри транзакции; в скрипте обновление идёт вне блока транзакции.
- `v_merchant_revenue` считает только выполненные заказы (`completed`),
  а `mv_group_sales` и запросы 7.4, 7.11, 7.12 — оплаченные, отправленные
  и выполненные (`paid`, `sent`, `completed`). Сравнивать эти суммы напрямую
  нельзя: у них разные базы. Представление `v_group_stats` выручку не считает
  и от выбора статусов не зависит.
- Средний рейтинг в `v_group_stats` игнорирует товары с `rating = 0` через
  `NULLIF`; если товары без отзывов нужно считать как оценку 0, формулу следует
  заменить на `AVG(g.rating)`.
- Демонстрационные заказы 1201 и 1202 и запись в `price_log` — часть сценария
  конкретного запуска. Они воспроизводятся при каждом запуске с нуля, но не
  накапливаются благодаря полной очистке в разделе 0.
- Отрицательные остатки и расхождение сумм счетов контролируются запросами
  в разделе 8, но не запрещены ограничениями на уровне таблиц: за корректность
  отвечают функции и триггеры, а прямые ручные `UPDATE` могут нарушить эти
  инварианты.

## Состав папки

| Файл | Что содержит |
|---|---|
| [`lab7.sql`](lab7.sql) | Итоговая сборка: очистка, 14 таблиц, наполнение, функции, триггеры, представления, витрина, индексы, аналитика, контроль |
| [`README_LR7.md`](README_LR7.md) | Пояснение к работе |
| [`../lab06/README_LR6.md`](../lab06/README_LR6.md) | Предыдущая работа — JSONB, индексы, `EXPLAIN` |
| [`../README.md`](../README.md) | Оглавление проекта |

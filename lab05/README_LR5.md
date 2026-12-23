# Лабораторная работа №5. Транзакции, PL/pgSQL, функции и триггеры

> [К оглавлению](../README.md) · Предыдущая: [ЛР4](../lab04/README_LR4.md) · Следующая: [ЛР6](../lab06/README_LR6.md)

Пятая работа переносит часть бизнес-логики маркетплейса на сторону СУБД:
показывает транзакции с подтверждением и откатом, оформляет заказ атомарной
функцией на PL/pgSQL, добавляет расчёт выручки, журнал изменения цен и
автоматический пересчёт рейтинга товара.

## Постановка задачи

| № | Пункт ТЗ | Что проверяется | Место в `lab5.sql` |
|---:|---|---|---|
| 1 | Расширить схему для рейтинга и журнала цен | Колонка `goods.rating` с `CHECK 0..5`, таблица `price_log` | Раздел 0 |
| 2 | Транзакция с `COMMIT` | Заказ 1201 оформлен, остаток уменьшен, счёт создан | Раздел 1 |
| 3 | Транзакция с ошибкой и `ROLLBACK` | Ошибка `CHECK` откатывает списание остатка | Раздел 2 |
| 4 | Функция атомарного оформления заказа | `create_purchase(account, address, goods[], qtys[])` | Раздел 3 |
| 5 | Проверка атомарности функции | Нехватка остатка → заказ не создан, остаток не изменён | Раздел 3 |
| 6 | Функция расчёта выручки за период | `merchant_revenue(merchant, from, to)` | Раздел 4 |
| 7 | Триггер аудита цены | Изменение `unit_price` пишется в `price_log`; смена названия — нет | Раздел 5 |
| 8 | Триггер пересчёта рейтинга | Вставка, изменение и удаление отзыва обновляют `goods.rating` | Раздел 6 |
| 9 | Контроль согласованности | `rating_mismatches = 0`, итоговые количества строк | Раздел 7 |

## Цель работы

Научиться управлять транзакциями, писать функции на PL/pgSQL с проверками
входных данных и обработкой исключений, использовать триггеры для аудита
и поддержания производных данных в согласованном состоянии.

## Запуск

Скрипт выполняется в базе `marketplace_v2` после работ №1–4. Команда запускается
из корня проекта `лабы 2`:

```bash
psql -U postgres -d marketplace_v2 -v ON_ERROR_STOP=1 -f lab05/lab5.sql
```

Порядок выполнения:

1. [`../lab01/lab1.sql`](../lab01/lab1.sql) — схема;
2. [`../lab02/lab2.sql`](../lab02/lab2.sql) — наполнение;
3. [`../lab03/lab3.sql`](../lab03/lab3.sql) — отчёты;
4. [`../lab04/lab4.sql`](../lab04/lab4.sql) — подготовка данных для аналитики;
5. `lab05/lab5.sql` — схема, функции, триггеры, демонстрации.

## Ход выполнения

### 0. Подготовка схемы

В таблицу `goods` добавляется рейтинг:

```sql
ALTER TABLE goods
    ADD COLUMN IF NOT EXISTS rating NUMERIC(3,2) NOT NULL DEFAULT 0;

ALTER TABLE goods DROP CONSTRAINT IF EXISTS ck_goods_rating;
ALTER TABLE goods
    ADD CONSTRAINT ck_goods_rating CHECK (rating BETWEEN 0 AND 5);
```

Рейтинг хранится с двумя знаками после запятой и может принимать значения
от 0 (нет отзывов) до 5 (высшая оценка).

Создаётся журнал изменения цен:

```sql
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
```

Поля журнала: кто (`logged_by`, по умолчанию текущий пользователь), когда
(`logged_at`), у какого товара и с какой цены на какую изменилась цена. Журнал
очищается (`TRUNCATE TABLE price_log RESTART IDENTITY;`), чтобы демонстрационные
записи не смешивались с прошлыми запусками.

В конце раздела выполняется первичный пересчёт рейтинга уже загруженных товаров
по 600 отзывам из работы №2:

```sql
UPDATE goods AS g
SET rating = COALESCE(
    (SELECT ROUND(AVG(f.stars), 2) FROM feedback AS f WHERE f.good_id = g.good_id),
    0
);
```

Товары 1–600 получают оценку единственного отзыва (от 1.00 до 5.00 в
зависимости от остатка `good_id % 5`), товары 601–1500 — 0.00.

### 1. Транзакция с подтверждением

Оформление заказа 1201 для аккаунта 1 и адреса 1:

```sql
SELECT on_hand AS stock_good1_before FROM stock_balances WHERE good_id = 1;  -- 44

BEGIN;
INSERT INTO purchases (account_id, address_id, state) VALUES (1, 1, 'paid');
INSERT INTO purchase_items (purchase_id, good_id, qty, price_at_purchase)
SELECT currval(pg_get_serial_sequence('purchases', 'purchase_id')), g.good_id, 2, g.unit_price
FROM goods AS g WHERE g.good_id = 1;
UPDATE stock_balances SET on_hand = on_hand - 2, last_change = now() WHERE good_id = 1;
INSERT INTO invoices (purchase_id, total, state, settled_at)
SELECT currval(pg_get_serial_sequence('purchases', 'purchase_id')),
       SUM(qty * price_at_purchase), 'settled', now()
FROM purchase_items
WHERE purchase_id = currval(pg_get_serial_sequence('purchases', 'purchase_id'));
COMMIT;
```

- `currval(...)` возвращает только что выданный `IDENTITY`-идентификатор заказа
  в рамках текущего сеанса; он же используется для позиции заказа и счёта.
- Остаток товара 1 уменьшается с 44 до 42 единиц.
- Позиция: товар 1, 2 шт., цена на момент покупки 22 673.93;
  счёт 1201 на сумму 45 347.86 руб. (`2 × 22 673.93`), статус `settled`.

После `COMMIT` данные видны другим сеансам и сохраняются в базе.

### 2. Транзакция с ошибкой и откатом

```sql
SELECT on_hand AS stock_good2_before_rollback FROM stock_balances WHERE good_id = 2;  -- 62

BEGIN;
UPDATE stock_balances SET on_hand = on_hand - 5, last_change = now() WHERE good_id = 2;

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
```

- Внутри транзакции остаток товара 2 становится 57, но изменение не
  зафиксировано.
- Попытка записать отрицательную цену товара 3 нарушает ограничение
  `ck_goods_price`. Вложенный блок `BEGIN ... EXCEPTION` перехватывает
  исключение `check_violation` и выводит сообщение
  «новая строка в отношении "goods" нарушает ограничение-проверку "ck_goods_price"».
- `ROLLBACK` отменяет всю транзакцию, включая успешное списание остатка.
  После отката остаток товара 2 снова равен 62.

### 3. Функция `create_purchase`

```sql
CREATE OR REPLACE FUNCTION create_purchase(
    p_account_id BIGINT,
    p_address_id BIGINT,
    p_good_ids   BIGINT[],
    p_qtys       INTEGER[]
) RETURNS BIGINT
LANGUAGE plpgsql
AS $$
-- 1. Проверить непустоту и одинаковую длину массивов.
-- 2. Проверить существование аккаунта и принадлежность адреса аккаунту.
-- 3. Для каждой позиции: товар существует и доступен,
--    строка stock_balances блокируется FOR UPDATE, остатка хватает.
-- 4. Вставить заказ 'created', затем позиции; списать остатки.
-- 5. Вставить счёт 'waiting' с суммой по позициям.
-- 6. Вернуть purchase_id.
$$;
```

Ключевые особенности реализации:

- **Проверка до изменений.** Сначала проверяются все позиции, и только потом
  вставляется заказ. Если товар снят с продажи, не найден или остатка не хватает,
  функция выбрасывает `RAISE EXCEPTION` с понятным текстом.
- **Блокировка строк склада.** `SELECT sb.on_hand ... FROM stock_balances sb
  WHERE sb.good_id = v_good_id FOR UPDATE` удерживает строку до конца
  транзакции и защищает от одновременного списания другими сеансами.
- **Атомарность.** Функция вызывается одним оператором SQL. Если ошибка возникла
  на любой итерации или при вставке позиции, PostgreSQL откатывает весь оператор
  вместе с уже выполненными изменениями.
- **Цена.** В `purchase_items.price_at_purchase` записывается текущая `unit_price`
  товара; по этой же цене считается сумма счёта.

**Успешное оформление заказа 1202:**

```sql
SELECT create_purchase(2, 2, ARRAY[1, 2]::BIGINT[], ARRAY[2, 3]::INTEGER[]) AS created_purchase_id;
```

| Результат | Значение |
|---|---|
| `created_purchase_id` | 1202 |
| Остаток товара 1 | 42 → 40 |
| Остаток товара 2 | 62 → 59 |
| Позиция (1202, 1) | 2 шт. × 22 673.93 |
| Позиция (1202, 2) | 3 шт. × 11 830.41 |
| Счёт 1202 | 80 839.09 руб., статус `waiting` |

**Проверка атомарности при нехватке остатка.** Вызывается заказ для аккаунта 3,
где первая позиция корректна (товар 1 — 1 шт.), а вторая требует 999 999 шт.
товара 2:

```sql
SELECT create_purchase(3, 3, ARRAY[1, 2]::BIGINT[], ARRAY[1, 999999]::INTEGER[]);
-- Ожидаемая ошибка: Недостаточно товара 2 на складе: доступно 59, запрошено 999999
```

Ошибка перехвачена в `DO`-блоке. Сравнение «до/после» подтверждает атомарность:

| Показатель | До вызова | После ошибки |
|---|---:|---:|
| Заказов в `purchases` | 1202 | 1202 |
| Остаток товара 1 | 40 | 40 |

То есть первая позиция не была списана, заказ 1203 не появился и счёт не создан.

### 4. Функция `merchant_revenue`

```sql
CREATE OR REPLACE FUNCTION merchant_revenue(
    p_merchant_id BIGINT,
    p_from        DATE,
    p_to          DATE
) RETURNS NUMERIC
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
    SELECT COALESCE(SUM(pi.qty * pi.price_at_purchase), 0),
           COUNT(DISTINCT p.purchase_id)
    INTO v_revenue, v_orders
    FROM merchants AS m
    INNER JOIN goods          AS g  ON g.merchant_id = m.merchant_id
    INNER JOIN purchase_items AS pi ON pi.good_id = g.good_id
    INNER JOIN purchases      AS p  ON p.purchase_id = pi.purchase_id
    WHERE m.merchant_id = p_merchant_id
      AND p.state IN ('paid', 'sent', 'completed')
      AND p.created_at::date BETWEEN p_from AND p_to;
    RAISE NOTICE 'Магазин %: выручка % руб. (заказов: %)', p_merchant_id, v_revenue, v_orders;
    RETURN v_revenue;
END;
$$;
```

В теле функции проверяются корректность периода (`from <= to`, даты не `NULL`)
и существование магазина. Суммируются только оплаченные/отправленные/выполненные
заказы за период включительно. Вызов:

```sql
SELECT merchant_revenue(1, current_date - 150, current_date) AS merchant_1_revenue;
```

Результат — **5 121 435.70 руб.**, уведомление — «Магазин 1: выручка 5121435.70 руб.
(заказов: 101)». В 101 заказ входят 100 заказов магазина 1, распределённых
по 150 дням в работе №4, и новый оплаченный заказ 1201 из раздела 1.

### 5. Триггер аудита изменения цены

```sql
CREATE OR REPLACE FUNCTION fn_log_price_change()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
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
```

Триггер срабатывает после обновления столбца `unit_price` для каждой строки.
`IS DISTINCT FROM` корректно обрабатывает `NULL`, хотя цена товара и так
объявлена `NOT NULL`.

Демонстрация:

```sql
SELECT unit_price FROM goods WHERE good_id = 3;          -- 28 193.24
UPDATE goods SET unit_price = unit_price + 1000 WHERE good_id = 3;  -- 29 193.24
UPDATE goods SET good_name = good_name || ' (акция)' WHERE good_id = 3;
```

| `log_id` | `good_id` | `price_before` | `price_after` | `logged_by` |
|---:|---:|---:|---:|---|
| 1 | 3 | 28 193.24 | 29 193.24 | `postgres` |

Изменение названия товара («Комплект 3» → «Комплект 3 (акция)») не входит
в список столбцов триггера и в журнал не попадает: в `price_log` ровно одна
строка. Поле `logged_by` заполнено значением по умолчанию `current_user`.

### 6. Триггер автоматического пересчёта рейтинга

```sql
CREATE OR REPLACE FUNCTION fn_recalc_good_rating()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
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
```

При удалении используется `OLD.good_id`, при вставке и обновлении — `NEW.good_id`.
Рейтинг всегда пересчитывается заново по всем отзывам товара, поэтому не зависит
от порядка операций. Демонстрация на товаре 1500, у которого изначально нет
отзывов:

| Шаг | Действие | `rating` товара 1500 |
|---|---|---:|
| 0 | До демонстрации | 0.00 |
| 1 | Вставлен отзыв аккаунта 1 с оценкой 5 | 5.00 |
| 2 | Вставлен отзыв аккаунта 2 с оценкой 3 | 4.00 |
| 3 | Оценка аккаунта 2 изменена на 4 | 4.50 |
| 4 | Оба отзыва удалены | 0.00 |

После демонстрации количество отзывов в таблице снова 600, а рейтинг товара 1500
рассчитан как 0.00.

### 7. Контроль согласованности

```sql
SELECT COUNT(*) AS rating_mismatches
FROM goods AS g
WHERE g.rating IS DISTINCT FROM COALESCE(
    (SELECT ROUND(AVG(f.stars), 2) FROM feedback AS f WHERE f.good_id = g.good_id),
    0
);
```

Результат `0`: сохранённые рейтинги всех 1500 товаров совпадают с пересчётом
по отзывам. Итоговые количества:

| Таблица | Строк |
|---|---:|
| `purchases` | 1202 |
| `purchase_items` | 3603 |
| `invoices` | 1202 |
| `price_log` | 1 |

## Полученные результаты

| Показатель | Значение |
|---|---|
| Таблиц в схеме после работы | 14 (добавлена `price_log`) |
| Именованных ограничений | 56 (`pk` 14, `fk` 19, `uq` 8, `ck` 15) |
| Заказ 1201 (транзакция с `COMMIT`) | создан, оплачен, остаток товара 1: 44 → 42 |
| Откат транзакции с ошибкой `CHECK` | остаток товара 2 остался 62 |
| Успешный вызов `create_purchase` | заказ 1202, остатки товаров 1 и 2: 40 и 59 |
| Неуспешный вызов `create_purchase` | заказов 1202/1202, остаток товара 1: 40/40 |
| `merchant_revenue(1, -150 дней, сегодня)` | 5 121 435.70 руб., 101 заказ |
| Записей в `price_log` | 1 (товар 3, 28 193.24 → 29 193.24) |
| Рейтинг товара 1500 в демонстрации | 0.00 → 5.00 → 4.00 → 4.50 → 0.00 |
| `rating_mismatches` | 0 |
| Заказов / позиций / счетов | 1202 / 3603 / 1202 |

## Самопроверка

Проверка новых объектов схемы:

```sql
SELECT table_name
FROM information_schema.tables
WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
ORDER BY table_name;                     -- 14 строк, включая price_log

SELECT constraint_type, COUNT(*) AS constraints_count
FROM information_schema.table_constraints
WHERE table_schema = 'public'
  AND constraint_name ~ '^(pk_|fk_|uq_|ck_)'
GROUP BY constraint_type
ORDER BY constraint_type;
```

Ожидается: `CHECK` — 15, `FOREIGN KEY` — 19, `PRIMARY KEY` — 14, `UNIQUE` — 8.

Проверка функций и триггеров:

```sql
SELECT routine_name
FROM information_schema.routines
WHERE routine_schema = 'public' AND routine_type = 'FUNCTION'
  AND routine_name IN ('create_purchase', 'merchant_revenue',
                       'fn_log_price_change', 'fn_recalc_good_rating')
ORDER BY routine_name;

SELECT DISTINCT event_object_table AS table_name, trigger_name
FROM information_schema.triggers
WHERE trigger_schema = 'public'
  AND trigger_name IN ('trg_goods_price_audit', 'trg_feedback_rating')
ORDER BY trigger_name;
```

`DISTINCT` нужен, потому что `information_schema.triggers` показывает по строке
на каждое событие: у `trg_feedback_rating` их три (`INSERT`, `UPDATE`, `DELETE`),
у `trg_goods_price_audit` — одно (`UPDATE`). Ожидаются 4 функции и 2 триггера:
`trg_feedback_rating` на `feedback`, `trg_goods_price_audit` на `goods`.

Проверка данных после демонстраций:

```sql
SELECT
    (SELECT COUNT(*) FROM purchases)      AS purchases_total,       -- 1202
    (SELECT COUNT(*) FROM purchase_items) AS purchase_items_total,  -- 3603
    (SELECT COUNT(*) FROM invoices)       AS invoices_total,        -- 1202
    (SELECT COUNT(*) FROM price_log)      AS price_log_rows,        -- 1
    (SELECT COUNT(*) FROM feedback)       AS feedback_total,        -- 600
    (SELECT COUNT(*) FROM goods AS g
      WHERE g.rating IS DISTINCT FROM COALESCE(
          (SELECT ROUND(AVG(f.stars), 2) FROM feedback AS f
            WHERE f.good_id = g.good_id), 0)) AS rating_mismatches;  -- 0
```

Проверка счёта 1202:

```sql
SELECT i.purchase_id, i.total, i.state,
       SUM(pi.qty * pi.price_at_purchase) AS items_total
FROM invoices AS i
JOIN purchase_items AS pi ON pi.purchase_id = i.purchase_id
WHERE i.purchase_id = 1202
GROUP BY i.purchase_id, i.total, i.state;
```

Ожидается `total = items_total = 80839.09`, `state = waiting`.

## Замечания и границы применимости

- Демонстрационные вставки заказов 1201 и 1202 не защищены от повторного
  запуска: при каждом новом запуске `lab5.sql` появляются ещё два заказа
  со следующими идентификаторами, а цена товара 3 увеличивается ещё на 1000 руб.
  (и в журнал добавляется новая строка после очистки). Для повторной чистой
  демонстрации сначала запускают [`../lab02/lab2.sql`](../lab02/lab2.sql) и
  [`../lab04/lab4.sql`](../lab04/lab4.sql). Объекты схемы (колонка, таблица,
  функции, триггеры) создаются с `IF NOT EXISTS` / `OR REPLACE` и повторный
  запуск не ломают.
- После работы №5 в схеме остаются колонка `goods.rating`, таблица `price_log`,
  функции, триггеры и представления. Если снова выполнить `lab2.sql`, его
  `TRUNCATE ... CASCADE` очистит и `price_log` (внешний ключ на `goods`),
  а вставка 600 отзывов запустит уже созданный триггер `trg_feedback_rating`,
  поэтому рейтинги товаров 1–600 пересчитаются автоматически, а у остальных
  останется значение по умолчанию `0`. `lab2.sql` не удаляет функции, триггеры
  и представления; колонка `specs` останется `NULL` до повторного запуска
  `lab6.sql`. Для чистой демонстрации после такого сброса заново выполняют
  `lab4.sql`–`lab6.sql` (представления из `lab3.sql` можно пересоздать,
  хотя они уже существуют и работают с новыми данными). В итоговой сборке
  работы №7 эта связка не нужна: там скрипт создаёт всё с нуля.
- Обе функции имеют `SECURITY INVOKER`: они выполняются с правами вызывающего
  пользователя и не обходят ограничения и права доступа.
- `create_purchase` блокирует строки `stock_balances` через `FOR UPDATE`.
  Если один и тот же товар указать в массиве дважды, проверка остатков пройдёт
  по каждой позиции отдельно, но вставка второй позиции нарушит первичный ключ
  `pk_purchase_items`, и весь вызов откатится. Отдельной проверки уникальности
  товаров в массиве нет — это осознанное упрощение.
- Триггер рейтинга слушает только `INSERT`, `UPDATE OF stars` и `DELETE`.
  Если изменить только комментарий (`UPDATE feedback SET comment = ...`),
  рейтинг не изменится, что корректно: он зависит только от оценок. При
  массовой загрузке отзывов триггер пересчитывает рейтинг после каждой строки,
  что для больших объёмов может быть медленнее группового пересчёта.
- Триггер аудита не пишет начальные цены товаров, а фиксирует только изменения
  `unit_price`; удаление товара удаляет его записи журнала (`ON DELETE CASCADE`).

## Состав папки

| Файл | Что содержит |
|---|---|
| [`lab5.sql`](lab5.sql) | Транзакции, функции `create_purchase` и `merchant_revenue`, триггеры, демонстрации |
| [`README_LR5.md`](README_LR5.md) | Пояснение к работе |
| [`../lab04/README_LR4.md`](../lab04/README_LR4.md) | Предыдущая работа — оконные функции |
| [`../lab06/README_LR6.md`](../lab06/README_LR6.md) | Следующая работа — JSONB, индексы, EXPLAIN |
| [`../README.md`](../README.md) | Оглавление проекта |

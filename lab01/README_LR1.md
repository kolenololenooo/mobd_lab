# Лабораторная работа №1. Проектирование схемы маркетплейса

> [К оглавлению](../README.md) · Следующая: [ЛР2](../lab02/README_LR2.md)

Работа закладывает фундамент проекта: описывает предметную область интернет-магазина
и создаёт в PostgreSQL 18 реляционную схему из 13 таблиц. Все ограничения названы
явно, связи между сущностями описаны внешними ключами, а скрипт можно запускать
повторно без ручной зачистки базы.

## Постановка задачи

| № | Требование | Что должно получиться | Место в `lab1.sql` |
|---:|---|---|---|
| 1 | Спроектировать 13 таблиц предметной области | Покупатели, магазины, каталог, корзины, заказы, счета, отгрузки, отзывы | Разделы 1–13 |
| 2 | Задать первичный ключ каждой таблице | Односоставные ключи `IDENTITY`, составные ключи в связующих таблицах | Блоки `CONSTRAINT pk_*` |
| 3 | Связать таблицы внешними ключами | 18 внешних ключей с осознанными `ON DELETE` / `ON UPDATE` | Блоки `CONSTRAINT fk_*` |
| 4 | Исключить дубли бизнес-данных | Уникальные логин, название магазина, группа каталога, счёт и отгрузка по заказу, один отзыв на товар от аккаунта | Блоки `CONSTRAINT uq_*` |
| 5 | Проверить допустимые значения | Цены и количества положительны, оценки 1–5, статусы из перечня, остаток не отрицателен | Блоки `CONSTRAINT ck_*` |
| 6 | Привести схему к третьей нормальной форме | Атрибуты атомарны, неполных и транзитивных зависимостей нет | Описание ниже |
| 7 | Сделать скрипт идемпотентным | Повторный запуск проходит без ошибок на пустой и заполненной базе | `ROLLBACK` + `DROP TABLE IF EXISTS ... CASCADE` |
| 8 | Подготовить ER-диаграмму | Графическая схема новой модели в векторе | [`lab01_er_diagram.svg`](lab01_er_diagram.svg) |

## Цель работы

Создать пустую базу «маркетплейса» с согласованными сущностями и строгими правилами
целостности, пригодную для наполнения в следующей работе и для аналитических запросов
в работах 3–7.

## Запуск

Файл рассчитан на выполнение в базе `marketplace_v2`, которую затем используют
лабораторные работы 2–6. Команда выполняется из корня проекта `лабы 2`:

```bash
psql -U postgres -d marketplace_v2 -v ON_ERROR_STOP=1 -f lab01/lab1.sql
```

Перед первым запуском базу нужно создать:

```bash
createdb marketplace_v2
```

Флаг `ON_ERROR_STOP=1` прерывает выполнение скрипта на первой же ошибке.

## Ход выполнения

### 1. Состав таблиц

| Группа | Таблица | Назначение | Первичный ключ |
|---|---|---|---|
| Пользователи | `accounts` | Учётные записи покупателей | `account_id` |
| Пользователи | `merchants` | Магазины, привязанные к аккаунту владельца | `merchant_id` |
| Каталог | `catalog_groups` | Иерархический справочник групп товаров | `group_id` |
| Каталог | `goods` | Карточки товаров | `good_id` |
| Каталог | `stock_balances` | Остаток товара на складе (1:1) | `good_id` |
| Корзина | `baskets` | Корзины аккаунтов | `basket_id` |
| Корзина | `basket_items` | Позиции корзин | `basket_id`, `good_id` |
| Доставка | `delivery_addresses` | Адреса доставки аккаунтов | `address_id` |
| Заказы | `purchases` | Оформленные заказы | `purchase_id` |
| Заказы | `purchase_items` | Позиции заказов с зафиксированной ценой | `purchase_id`, `good_id` |
| Заказы | `invoices` | Счета по заказам (1:1) | `invoice_id` |
| Обратная связь | `feedback` | Отзывы с оценкой от 1 до 5 | `feedback_id` |
| Логистика | `shipments` | Отгрузки по заказам (1:1) | `shipment_id` |

Все суррогатные ключи объявлены как `BIGINT GENERATED ALWAYS AS IDENTITY`:
приложение не может случайно записать в ключ произвольное значение, а значения
выдаются базой по порядку. Исключение — справочник `catalog_groups`, строки которого
в следующей работе загружаются с явными идентификаторами через `OVERRIDING SYSTEM VALUE`.

### 2. Обоснование третьей нормальной формы

- **1НФ.** В таблицах нет повторяющихся групп и массивов: одна строка описывает один
  объект или одну связь. Например, позиции заказа вынесены в отдельную таблицу
  `purchase_items`, а не хранятся списком в поле `purchases`.
- **2НФ.** Составные первичные ключи есть только у `basket_items` и `purchase_items`.
  Все неключевые столбцы этих таблиц (`qty`, `put_at`, `price_at_purchase`) зависят
  от всего ключа целиком: например, количество определяется парой «заказ + товар».
  У `stock_balances` ключ односоставный.
- **3НФ.** Название магазина хранится только в `merchants`, название группы — только
  в `catalog_groups`, название товара — только в `goods`. Товар ссылается на магазин
  и группу идентификаторами, поэтому изменение названия магазина не требует
  обновления сотен строк каталога. В `purchase_items` намеренно сохранена цена
  `price_at_purchase`: это исторический снимок цены на момент покупки, а не
  дубликат текущей `goods.unit_price`. Сумма счёта в `invoices.total` также
  фиксируется при оформлении заказа и не зависит от другого неключевого атрибута
  этой же таблицы.

### 3. Первичные ключи

Суррогатный ключ и уникальный бизнес-ключ разделены. Например, у аккаунта
`account_id` — технический ключ, а `login` объявлен отдельным ограничением `UNIQUE`:

```sql
CREATE TABLE accounts (
    account_id    BIGINT GENERATED ALWAYS AS IDENTITY,
    login         TEXT        NOT NULL,
    pass_hash     TEXT        NOT NULL,
    given_name    TEXT        NOT NULL,
    family_name   TEXT        NOT NULL,
    registered_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT pk_accounts PRIMARY KEY (account_id),
    CONSTRAINT uq_accounts_login UNIQUE (login),
    CONSTRAINT ck_accounts_login_len CHECK (char_length(login) >= 4)
);
```

В связующих таблицах используется составной первичный ключ. Он одновременно
запрещает дублирование позиции и служит индексом для поиска:

```sql
CREATE TABLE basket_items (
    basket_id BIGINT      NOT NULL,
    good_id   BIGINT      NOT NULL,
    qty       INTEGER     NOT NULL,
    put_at    TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT pk_basket_items PRIMARY KEY (basket_id, good_id),
    CONSTRAINT ck_basket_items_qty CHECK (qty > 0)
);
```

Связи «один к одному» оформлены через первичный ключ-ссылку (`stock_balances.good_id`)
или через `UNIQUE` на столбце внешнего ключа (`invoices.purchase_id`,
`shipments.purchase_id`, `merchants.owner_account_id`).

### 4. Внешние ключи и правила удаления

| Дочерняя таблица | Столбец | Родительская таблица | `ON DELETE` | Смысл правила |
|---|---|---|---|---|
| `merchants` | `owner_account_id` | `accounts` | `RESTRICT` | Аккаунт с магазином нельзя удалить |
| `catalog_groups` | `parent_group_id` | `catalog_groups` | `RESTRICT` | Нельзя удалить группу с подгруппами |
| `goods` | `merchant_id` | `merchants` | `RESTRICT` | Магазин с товарами сохраняется |
| `goods` | `group_id` | `catalog_groups` | `RESTRICT` | Группу с товарами удалить нельзя |
| `stock_balances` | `good_id` | `goods` | `CASCADE` | Остаток удаляется вместе с товаром |
| `baskets` | `account_id` | `accounts` | `CASCADE` | Корзины удаляются вместе с аккаунтом |
| `basket_items` | `basket_id` | `baskets` | `CASCADE` | Позиции исчезают вместе с корзиной |
| `basket_items` | `good_id` | `goods` | `RESTRICT` | Товар из корзины не удаляется |
| `delivery_addresses` | `account_id` | `accounts` | `CASCADE` | Адреса принадлежат аккаунту |
| `purchases` | `account_id` | `accounts` | `RESTRICT` | История заказов не пропадает |
| `purchases` | `address_id` | `delivery_addresses` | `SET NULL` | Заказ остаётся без адреса |
| `purchase_items` | `purchase_id` | `purchases` | `CASCADE` | Позиции удаляются вместе с заказом |
| `purchase_items` | `good_id` | `goods` | `RESTRICT` | Проданный товар защищён от удаления |
| `invoices` | `purchase_id` | `purchases` | `CASCADE` | Счёт живёт вместе с заказом |
| `feedback` | `account_id` | `accounts` | `CASCADE` | Отзывы удаляются вместе с аккаунтом |
| `feedback` | `good_id` | `goods` | `CASCADE` | Отзывы удаляются вместе с товаром |
| `shipments` | `purchase_id` | `purchases` | `CASCADE` | Отгрузка привязана к заказу |
| `shipments` | `address_id` | `delivery_addresses` | `SET NULL` | Отгрузка сохраняется без адреса |

Для всех внешних ключей указано `ON UPDATE CASCADE`: суррогатные ключи не меняются,
но правило делает ссылки устойчивыми к обновлению первичного ключа. Два внешних
ключа объявлены необязательными (`purchases.address_id`, `shipments.address_id`):
заказ или отгрузка могут существовать без сохранённого адреса, например после
удаления адреса из справочника. Самоссылка `catalog_groups.parent_group_id` тоже
допускает `NULL` — так помечаются корневые группы.

Пример объявления ключа с правилом `SET NULL`:

```sql
    CONSTRAINT fk_purchases_address FOREIGN KEY (address_id)
        REFERENCES delivery_addresses (address_id)
        ON DELETE SET NULL ON UPDATE CASCADE,
    CONSTRAINT ck_purchases_state CHECK
        (state IN ('created', 'paid', 'packing', 'sent', 'completed', 'cancelled'))
```

### 5. Уникальность, проверки и значения по умолчанию

Уникальные ограничения (`uq_*`):

- `accounts.login` — логин одного покупателя;
- `merchants.owner_account_id` — у аккаунта не больше одного магазина;
- `merchants.shop_name` — название магазина не повторяется;
- `catalog_groups.group_name` — название группы уникально;
- `invoices.purchase_id`, `shipments.purchase_id` — по одному счёту и одной отгрузке на заказ;
- `shipments.track_no` — трек-номер уникален;
- `feedback (account_id, good_id)` — один отзыв на товар от аккаунта.

Проверки `CHECK` (`ck_*`) покрывают:

- длину логина (`>= 4`);
- запрет ссылки группы на саму себя;
- положительную цену товара и положительные цены/количества в позициях и счетах;
- неотрицательный остаток склада;
- оценку отзыва в диапазоне `1..5`;
- статусы: корзина — `open`, `converted`, `dropped`; заказ — `created`, `paid`,
  `packing`, `sent`, `completed`, `cancelled`; счёт — `waiting`, `settled`,
  `declined`, `refunded`; отгрузка — `new`, `packed`, `in_transit`, `delivered`,
  `returned`.

Значения по умолчанию заданы для времени создания (`now()`), признака наличия
товара (`TRUE`), состояния корзины (`open`), заказа (`created`), счёта (`waiting`),
отгрузки (`new`) и остатка (`0`).

### 6. Повторный запуск скрипта

В начале `lab1.sql` выполняются `ROLLBACK` и удаление таблиц в порядке, обратном
зависимостям:

```sql
ROLLBACK;

DROP TABLE IF EXISTS price_log CASCADE;
DROP TABLE IF EXISTS shipments CASCADE;
DROP TABLE IF EXISTS feedback CASCADE;
-- ... остальные таблицы ...
DROP TABLE IF EXISTS catalog_groups CASCADE;
DROP TABLE IF EXISTS accounts CASCADE;
```

`price_log` в этой работе ещё не создаётся, но строка удаления оставлена заранее:
она безвредна на пустой базе и пригодится, если схема уже дополнялась работой 5.
Каскадное удаление не выдаёт ошибок на пустой базе, поэтому скрипт одинаково
работает при первом и повторном запуске.

## Полученные результаты

| Показатель | Значение |
|---|---:|
| Таблиц в схеме `public` | 13 |
| Первичных ключей (`pk_*`) | 13 |
| Внешних ключей (`fk_*`) | 18 |
| Уникальных ограничений (`uq_*`) | 8 |
| Проверок `CHECK` (`ck_*`) | 13 |
| Всего именованных ограничений | 52 |
| Повторный запуск | код возврата `0`, ошибок нет |

Диаграмма связей хранится в [`lab01_er_diagram.svg`](lab01_er_diagram.svg):
на ней показаны 13 сущностей, состав ключей, типы связей и необязательные внешние
ключи; сплошная линия означает обязательную связь, пунктир — ссылку, допускающую `NULL`.

## Самопроверка

Список созданных таблиц:

```sql
SELECT table_name
FROM information_schema.tables
WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
ORDER BY table_name;
```

Ожидаются 13 строк: `accounts`, `basket_items`, `baskets`, `catalog_groups`,
`delivery_addresses`, `feedback`, `goods`, `invoices`, `merchants`, `purchase_items`,
`purchases`, `shipments`, `stock_balances`.

Подсчёт именованных ограничений:

```sql
SELECT constraint_type, COUNT(*) AS named_constraints
FROM information_schema.table_constraints
WHERE table_schema = 'public'
  AND constraint_name ~ '^(pk_|fk_|uq_|ck_)'
GROUP BY constraint_type
ORDER BY constraint_type;
```

Ожидаемый результат: `CHECK` — 13, `FOREIGN KEY` — 18, `PRIMARY KEY` — 13,
`UNIQUE` — 8. Если не фильтровать имена, `information_schema` дополнительно
покажет ограничения `NOT NULL` как `CHECK`; для схемы из 13 таблиц их 55,
поэтому без фильтра получится 68 проверок вместо 13.

Проверка необязательных ссылок:

```sql
SELECT table_name, column_name
FROM information_schema.columns
WHERE table_schema = 'public'
  AND is_nullable = 'YES'
  AND column_name IN ('parent_group_id', 'address_id', 'about', 'details', 'comment')
ORDER BY table_name, column_name;
```

## Замечания и границы применимости

- После создания база пуста; данные добавляет [`../lab02/lab2.sql`](../lab02/lab2.sql).
- Скрипт удаляет таблицы через `DROP ... CASCADE` — запускать его можно только
  в учебной базе.
- Помимо первичных и уникальных ключей индексы не создаются: оптимизация запросов
  и JSONB-индексы вынесены в [`../lab06/lab6.sql`](../lab06/lab6.sql).
- Схема не контролирует межтабличные правила: например, что сумма счёта равна
  сумме позиций заказа или что остаток не уходит в минус при продаже. Эти правила
  реализуются функциями и триггерами в [`../lab05/lab5.sql`](../lab05/lab5.sql).
- Статусы заказа, счёта и отгрузки намеренно разделены: заказ проходит этапы
  `created → paid → packing → sent → completed`, счёт фиксирует оплату
  (`waiting`, `settled`, `declined`, `refunded`), а отгрузка — перемещение товара.

## Состав папки

| Файл | Что содержит |
|---|---|
| [`lab1.sql`](lab1.sql) | DDL: 13 таблиц, ключи, ограничения, очистка |
| [`lab01_er_diagram.svg`](lab01_er_diagram.svg) | ER-диаграмма схемы (векторный формат) |
| [`README_LR1.md`](README_LR1.md) | Пояснение к работе |
| [`../lab02/README_LR2.md`](../lab02/README_LR2.md) | Следующая работа — наполнение данными |
| [`../README.md`](../README.md) | Оглавление проекта |

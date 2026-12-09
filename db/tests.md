# Протокол тестирования FoodExpress

Результаты фактического автоматизированного прогона восстановленного архива. Проверки через ASSERT выполнялись с `plpgsql.check_asserts=on` и `ON_ERROR_STOP=1`; при ложном условии прогон останавливается. Это не протокол самостоятельного ручного прогона. Там, где точный запрос шаблона не запускался, это явно указано.

Источник: [журнал прогона от 09.12.2026](https://github.com/repakkun/Sakharov_Ilya_Foodexpress/actions/runs/48380433505), job 148576658457. SQL и backup текущей версии совпадают с проверенными файлами по Git blob SHA.

## Окружение

| Параметр | Значение |
|---|---|
| PostgreSQL version | PostgreSQL 16.16 (Debian 16.16-1.pgdg13+1) |
| Дата проверки | 09.12.2026, 18:59 UTC |
| Схема | `sakharov_food` |
| Роль-аудитор | `inspector`, прямое подключение |

Все проверки — под `inspector`, если не указано иное.

Факт — результат из журнала или успешного ASSERT; если запрос не выполнялся отдельно, указано основание и ограничение проверки. Параметры в угловых скобках в исходных примерах E.3/E.4 необходимо заменить связанными ID одной записи. Для E.2 необходимо передать остальные аргументы процедуры.

---

## A. Подготовка

### A.1. Восстановление бэкапа

Ожидается: без ошибок.
Факт: В отдельной БД `food_restore` предварительно созданы `exts` и `uuid-ossp`, затем выполнен `pg_restore --exit-on-error --no-owner --no-acl`; шаг завершился успешно.

Вердикт: OK.

### A.2. Переключение на inspector

```sql
SET ROLE inspector;
SET search_path TO sakharov_food, exts;
SELECT current_user;
```

Ожидается: `inspector`.
Факт: Прямое подключение к восстановленной БД: `current_user = inspector`, `current_database = food_restore`. Не имитация через SET ROLE.

Вердикт: OK.

---

## B. FOOD-101: Структура схемы

### B.1. Схема существует

```sql
SELECT schema_name FROM information_schema.schemata
WHERE schema_name LIKE '%_food';
```

Ожидается: `sakharov_food`.
Факт: Под `inspector` запущены процедуры в `sakharov_food`; запросы к каталогам по этой схеме вернули 13 объектов и 12 таблиц. Сам запрос списка схем не выведен отдельно.

Вердикт: OK (функциональная проверка).

### B.2. Схема `exts` с `uuid-ossp`

```sql
SELECT extname, extnamespace::regnamespace AS schema
FROM pg_extension WHERE extname = 'uuid-ossp';
```

Ожидается: `uuid-ossp`, схема `exts`.
Факт: При подготовке обеих БД успешно выполнены CREATE SCHEMA exts и CREATE EXTENSION uuid-ossp WITH SCHEMA exts. UUID генерировались при тестах без ошибок. Отдельный SELECT к pg_extension не запускался.

Вердикт: OK (создание и использование).

### B.3. Все 12 исходных таблиц + N после нормализации

```sql
SELECT table_name FROM information_schema.tables
WHERE table_schema = 'sakharov_food'
ORDER BY table_name;
```

Ожидается: `address`, `client`, `client_address`, `courier`, `courier_pay`, `order`, `order_structure`, `payment`, `product`, `product_category`, `restaurant`, `review` (12 + N штук).
Факт: `information_schema.tables`: 13 (включая `how_much_money`); `pg_catalog.pg_tables`: 12. Все таблицы использованы генератором, затем очищены. Отдельный список имён не выводился.

Вердикт: OK (количество и использование).

### B.4. Все PK — `uuid`

```sql
SELECT table_name, column_name, data_type
FROM information_schema.columns
WHERE table_schema = 'sakharov_food'
  AND column_name LIKE '%_id'
  AND data_type != 'uuid';
```

Ожидается: пусто.
Факт: ASSERT по всем внутренним столбцам с суффиксом `_id` прошёл, с исключением `payment.transaction_id`. Последний имеет тип varchar, поскольку это внешний ID по BR-8.3. Исходный запрос шаблона без исключения вернёт этот столбец; это осознанное отличие, а не утверждение о пустом результате.

Вердикт: Расхождение с буквальным запросом шаблона.

### B.5. Enum-типы

```sql
SELECT t.typname, array_agg(e.enumlabel ORDER BY e.enumsortorder) AS values
FROM pg_type t
JOIN pg_enum e ON t.oid = e.enumtypid
JOIN pg_namespace n ON n.oid = t.typnamespace
WHERE n.nspname = 'sakharov_food'
GROUP BY t.typname
ORDER BY t.typname;
```

Ожидается: 8 типов со значениями из constraints.md.
Факт: ASSERT подтвердил 8 enum-типов; полный перечень значений отдельным запросом в этом прогоне не выводился.

Вердикт: OK по количеству; значения отдельно не проверены.

### B.6. FK-ограничения

```sql
SELECT conname, conrelid::regclass AS tbl, confrelid::regclass AS ref
FROM pg_constraint
WHERE contype = 'f'
  AND connamespace = 'sakharov_food'::regnamespace
ORDER BY tbl, conname;
```

Ожидается: не менее 15 FK, все из erd.md.
Факт: ASSERT подтвердил не менее 15 FK; в отдельном предыдущем аудите на 18.7 было 16. DDL схемы с тех пор изменён только добавлением индексов. Список FK отдельно не выводился.

Вердикт: OK по количеству; полный список отдельно не проверен.

### B.7. Пароль — MD5

```sql
SELECT length(password) AS len, password
FROM client LIMIT 5;
```

Ожидается: `len = 32`, hex-строка.
Факт: На первых 10 клиентах ASSERT NOT EXISTS с регулярным выражением `^[0-9a-f]{32}$` выполнен успешно; невалидных паролей 0.

Вердикт: OK.

---

## C. FOOD-102: `insert_test_data(value)`

### C.1. Чистая схема

```sql
CALL erase_test_data();
```

Ожидается: без ошибок.
Факт: Два последовательных CALL erase_test_data() прошли без ошибок. В конце теста дополнительно подтверждены 0 строк во всех 12 таблицах.

Вердикт: OK.

### C.2. Первый запуск

```sql
CALL insert_test_data(10);
```

Ожидается: без ошибок.
Факт: CALL insert_test_data(10) выполнен успешно на чистой схеме.

Вердикт: OK.

### C.3. Распределение строк (BR-11.7)

```sql
SELECT 'client' AS tbl, count(*) FROM client
UNION ALL SELECT 'courier', count(*) FROM courier
UNION ALL SELECT 'product_category', count(*) FROM product_category
UNION ALL SELECT 'restaurant', count(*) FROM restaurant
UNION ALL SELECT 'address', count(*) FROM address
UNION ALL SELECT 'product', count(*) FROM product
UNION ALL SELECT 'order', count(*) FROM "order"
UNION ALL SELECT 'review', count(*) FROM review
UNION ALL SELECT 'payment', count(*) FROM payment
ORDER BY tbl;
```

Ожидается: 10, 10, 10, 10, 50, 50, 50, 50, 50.
Факт: ASSERT подтвердил 10 строк в client, courier, product_category, restaurant; по 50 в address, product, order, review, payment; 60 в courier_pay; client_address ≥40; order_structure ≥50. После второго вызова первые четыре таблицы содержат по 20 строк, следующие пять по 100, courier_pay — 120.

Вердикт: OK.

### C.4. Адреса ресторанов vs клиентов (BR-11.7)

```sql
SELECT 'restaurant addresses' AS cat, count(*) FROM restaurant WHERE address_id IS NOT NULL
UNION ALL
SELECT 'total addresses', count(*) FROM address;
```

Ожидается: 10 ресторанных адресов, 50 всего → 40 клиентских.
Факт: Проверены 10 ресторанов и 50 адресов, restaurant.address_id имеет NOT NULL и UNIQUE. Связи клиентских адресов проверены, всего связей ≥40. Отдельный запрос числа адресов ресторанов не выводился.

Вердикт: OK (счётчики и ограничения).

### C.5. Нет пустых строк (BR-11.3)

```sql
SELECT count(*) FROM client WHERE login = '' OR password = '' OR phone_number = '';
-- и аналогично для других varchar-полей с NOT NULL
```

Ожидается: 0.
Факт: Общий запрос по пустым строкам во всех обязательных текстовых полях в последнем прогоне не запускался; MD5 проверен отдельно в B.7.

Вердикт: Не проверено отдельным запросом.

### C.6. Нет NULL там, где запрещено (BR-11.3)

```sql
SELECT count(*) FROM "order" WHERE client_id IS NULL OR restaurant_id IS NULL
  OR courier_id IS NULL OR address_id IS NULL OR total_amount IS NULL;
-- и аналогично для других NOT NULL полей
```

Ожидается: 0.
Факт: ASSERT подтвердил отсутствие NULL в courier_id в сгенерированных заказах, включая сценарий 550 заказов. Остальные перечисленные поля имеют NOT NULL. Отдельно проверено создание заказа без курьера вне генератора (замечание преподавателя).

Вердикт: OK.

### C.7. Минимум один активный курьер (BR-6.6)

```sql
SELECT count(*) FROM courier WHERE status != 'уволен';
```

Ожидается: `>= 1`.
Факт: ASSERT EXISTS подтвердил хотя бы одного неуволенного курьера после двух вызовов и отдельно при value=1. Точное число активных в журнале не выводилось.

Вердикт: OK.

### C.8. `courier_pay` консистентен с правилами (BR-10.2)

```sql
SELECT cp.year, cp.month, cp.courier_id, cp.amount, cp.coefficient_used,
       round(coalesce((
           SELECT sum(o.commission)
           FROM "order" o
           WHERE o.courier_id = cp.courier_id
             AND o.status = 'доставлен'
             AND extract(year  from o.order_timestamp) = cp.year
             AND extract(month from o.order_timestamp) = cp.month
       ), 0) * cp.coefficient_used, 2) AS expected_amount
FROM courier_pay cp
LIMIT 20;
```

Ожидается: `amount = expected_amount` в каждой строке.
Факт: ASSERT по всем 120 выплатам после двух вызовов и всем 660 выплатам после 11 вызовов подтвердил совпадение суммы с комиссией × коэффициент. Проверено и по месяцу создания заказа из шаблона, и по месяцу доставки в первом сценарии. Число расхождений — 0.

Вердикт: OK.

### C.9. Повторный вызов не ломает

```sql
DO $$
BEGIN
    FOR i IN 1..10 LOOP
        CALL insert_test_data(10);
    END LOOP;
END $$;
```

Ожидается: без ошибок, данные добавляются или заменяются (по решению студента, задокументированному в constraints.md).
Факт: После начального вызова выполнен цикл из 10 дополнительных CALL insert_test_data(10): 550 заказов, 550 платежей, 660 выплат, 0 расхождений в проверках C.6/C.8. Значения подтверждены ASSERT.

Вердикт: OK.

---

## D. Проверки бизнес-правил на сгенерированных данных

### D.1. Все FK валидны (нет orphans)

```sql
SELECT 'order_structure → order' AS fk, count(*) AS orphans
FROM order_structure os
LEFT JOIN "order" o ON os.order_id = o.order_id
WHERE o.order_id IS NULL
UNION ALL
SELECT 'order_structure → product', count(*)
FROM order_structure os
LEFT JOIN product p ON os.product_id = p.product_id
WHERE p.product_id IS NULL
UNION ALL
SELECT 'payment → order', count(*)
FROM payment pmt
LEFT JOIN "order" o ON pmt.order_id = o.order_id
WHERE o.order_id IS NULL
UNION ALL
SELECT 'review → order', count(*)
FROM review r
LEFT JOIN "order" o ON r.order_id = o.order_id
WHERE o.order_id IS NULL
UNION ALL
SELECT 'courier_pay → courier', count(*)
FROM courier_pay cp
LEFT JOIN courier c ON cp.courier_id = c.courier_id
WHERE c.courier_id IS NULL
UNION ALL
SELECT 'client_address → client', count(*)
FROM client_address ca
LEFT JOIN client c ON ca.client_id = c.client_id
WHERE c.client_id IS NULL
UNION ALL
SELECT 'client_address → address', count(*)
FROM client_address ca
LEFT JOIN address a ON ca.address_id = a.address_id
WHERE a.address_id IS NULL;
```

Ожидается: все 0.
Факт: Выполнены генерация, проверки связей заказа, отзыва и адреса клиента, а также проверка наличия FK. Отдельный UNION ALL для всех семи связей не запускался.

Вердикт: Частично: связи проверены, точный запрос не запускался.

### D.2. Минимальная сумма заказа (BR-1.8)

```sql
SELECT count(*) FROM "order" WHERE total_amount < 1000;
```

Ожидается: 0.
Факт: Генерация прошла с действующим CHECK (total_amount >= 1000). Отдельный COUNT из шаблона не запускался.

Вердикт: OK по ограничению; отдельный запрос не запускался.

### D.3. Комиссия = 10% (BR-1.4)

```sql
SELECT count(*) FROM "order" WHERE round(order_amount * 0.10, 2) != commission;
```

Ожидается: 0.
Факт: Генерация прошла с действующим CHECK на комиссию 10%. Отдельный COUNT из шаблона не запускался.

Вердикт: OK по ограничению; отдельный запрос не запускался.

### D.4. `total_amount = order_amount + commission`

```sql
SELECT count(*) FROM "order"
WHERE round(order_amount + commission, 2) != total_amount;
```

Ожидается: 0.
Факт: Генерация прошла с действующим CHECK на сумму заказа и отдельным ASSERT на равенство order_amount сумме позиций. Отдельный COUNT из шаблона не запускался.

Вердикт: OK по ограничению; отдельный запрос не запускался.

### D.5. Дата доставки не раньше создания (BR-7.13)

```sql
SELECT count(*) FROM "order"
WHERE delivery_timestamp IS NOT NULL AND delivery_timestamp < order_timestamp;
```

Ожидается: 0.
Факт: Генерация прошла с действующим CHECK даты доставки; отдельными ASSERT проверены отсутствие будущих дат и период последних шести месяцев. Точный COUNT из шаблона не запускался.

Вердикт: OK по ограничению; отдельный запрос не запускался.

### D.6. Адрес доставки принадлежит клиенту (BR-7.4)

```sql
SELECT count(*) FROM "order" o
LEFT JOIN client_address ca
  ON ca.client_id = o.client_id AND ca.address_id = o.address_id
WHERE ca.client_id IS NULL;
```

Ожидается: 0.
Факт: ASSERT NOT EXISTS с LEFT JOIN client_address по паре client_id/address_id прошёл; заказов с чужим адресом нет.

Вердикт: OK.

### D.7. Все блюда в заказе из одного ресторана (BR-7.3)

```sql
SELECT count(DISTINCT os.order_id)
FROM order_structure os
JOIN "order" o ON os.order_id = o.order_id
JOIN product p ON os.product_id = p.product_id
WHERE p.restaurant_id != o.restaurant_id;
```

Ожидается: 0.
Факт: ASSERT NOT EXISTS для несовпадения restaurant_id заказа и блюда прошёл; нарушений 0.

Вердикт: OK.

### D.8. Ровно одна успешная оплата на заказ (BR-8.1)

```sql
SELECT order_id, count(*) AS cnt
FROM payment
WHERE status = 'успех'
GROUP BY order_id
HAVING count(*) != 1;
```

Ожидается: пусто.
Факт: ASSERT на число успешных платежей для каждого заказа (включая заказы без платежей через LEFT JOIN) прошёл. В отдельном сценарии СУБД отклонила вторую успешную оплату.

Вердикт: OK.

### D.9. Сумма оплаты = `total_amount` заказа (BR-8.4)

```sql
SELECT count(*) FROM payment p
JOIN "order" o ON p.order_id = o.order_id
WHERE p.amount != o.total_amount;
```

Ожидается: 0.
Факт: ASSERT NOT EXISTS для p.amount<>o.total_amount прошёл; расхождений 0.

Вердикт: OK.

### D.10. Нет дубликатов в `client_address` (BR-2.5)

```sql
SELECT client_id, address_id, count(*)
FROM client_address
GROUP BY client_id, address_id
HAVING count(*) > 1;
```

Ожидается: пусто.
Факт: Генерация прошла с действующим составным PK (client_id,address_id). Отдельная группировка с HAVING count(*)>1 не запускалась.

Вердикт: OK по ограничению; отдельный запрос не запускался.

### D.11. Нет дубликатов в `order_structure` (BR-7.16)

```sql
SELECT order_id, product_id, count(*)
FROM order_structure
GROUP BY order_id, product_id
HAVING count(*) > 1;
```

Ожидается: пусто.
Факт: Генерация прошла с действующим составным PK (order_id,product_id). Отдельная группировка с HAVING count(*)>1 не запускалась.

Вердикт: OK по ограничению; отдельный запрос не запускался.

### D.12. `work_end > work_start` (BR-4.4)

```sql
SELECT count(*) FROM restaurant WHERE work_end <= work_start;
```

Ожидается: 0.
Факт: Генерация ресторанов прошла с действующим CHECK work_end > work_start. Отдельный COUNT не запускался.

Вердикт: OK по ограничению; отдельный запрос не запускался.

### D.13. `dismissal_date >= hire_date` (BR-6.3)

```sql
SELECT count(*) FROM courier
WHERE dismissal_date IS NOT NULL AND dismissal_date < hire_date;
```

Ожидается: 0.
Факт: Генерация курьеров прошла с действующим CHECK dismissal_date >= hire_date. Отдельный COUNT не запускался.

Вердикт: OK по ограничению; отдельный запрос не запускался.

### D.14. Рейтинг блюд/ресторанов соответствует отзывам (BR-9.6)

```sql
-- product.rating = AVG(review.rating) по отзывам на блюдо
SELECT p.product_id, p.rating,
       (SELECT round(avg(r.rating), 2) FROM review r
        WHERE r.entity_type = 'блюдо' AND r.entity_id = p.product_id) AS expected
FROM product p
WHERE p.rating IS NOT NULL
LIMIT 20;
```

Ожидается: `rating = expected`.
Факт: ASSERT сравнил рейтинг каждого блюда и ресторана с round(avg(review.rating),2) через IS DISTINCT FROM, в том числе NULL. Расхождений 0.

Вердикт: OK.

---

## E. Функции и процедуры

### E.1. `add_product` — успешный вызов

```sql
SELECT count(*) AS before FROM product;

CALL add_product(
    p_restaurant_id => (SELECT restaurant_id FROM restaurant LIMIT 1),
    p_product_category_id => (SELECT product_category_id FROM product_category LIMIT 1),
    p_name => 'Тестовое блюдо',
    p_price => 250,
    p_rating => 4.5,
    p_status => 'доступно',
    p_description => 'Описание'
    -- + photo_url если есть
);

SELECT count(*) AS after FROM product;
```

Ожидается: `after = before + 1`.
Факт: Именованный CALL add_product выполнен с p_name='Тестовое блюдо', p_price=750, p_rating=NULL, p_status='доступно'. ASSERT подтвердил наличие нового product_id. Счётчики до/после не выводились.

Вердикт: OK (вставка подтверждена).

### E.2. `add_product` — падает на несуществующий ресторан

```sql
CALL add_product(
    p_restaurant_id => '00000000-0000-0000-0000-000000000000',
    -- остальные аргументы
);
```

Ожидается: ошибка с внятным сообщением.
Факт: В контрольном вызове передан случайный несуществующий UUID ресторана; получено исключение foreign_key_violation (SQLSTATE 23503). Аналогично проверена отсутствующая категория. Цена -1 отклонена с check_violation (23514). Текст ошибок перехвачен в DO-блоке, не выведен.

Вердикт: OK.

### E.3. `rating_change` — пересчитывает рейтинг

```sql
-- Выбрать заказ, блюдо и клиента
SELECT p.product_id, p.rating FROM product p WHERE p.rating IS NOT NULL LIMIT 1;

-- Вставить отзыв на это блюдо
INSERT INTO review (review_id, client_id, review_timestamp, entity_id, entity_type, order_id, description, rating)
VALUES (
    exts.uuid_generate_v4(),
    (SELECT client_id FROM client LIMIT 1),
    localtimestamp,
    <product_id>,
    'блюдо',
    (SELECT order_id FROM "order" LIMIT 1),
    'Тестовый отзыв',
    5
);

SELECT rating FROM product WHERE product_id = <product_id>;
```

Ожидается: `rating` пересчитан.
Факт: В тесте создано контрольное блюдо, позиция заказа и отзыв с корректными связанными ID. После вставки рейтинг 3, после UPDATE отзыва — 5. При переносе отзыва на ресторан рейтинг блюда стал NULL. Все три значения подтверждены ASSERT.

Вердикт: OK.

### E.4. `rating_change` — удаление отзыва

```sql
-- Удалить отзыв из E.3
DELETE FROM review WHERE review_id = <review_id>;

SELECT rating FROM product WHERE product_id = <product_id>;
```

Ожидается: если других отзывов нет — `rating IS NULL`; иначе — пересчитан.
Факт: Удаление отзыва на ресторан выполнено; ASSERT подтвердил соответствие оставшимся отзывам (включая NULL). У блюда отдельно проверено исчезновение последнего отзыва при переносе.

Вердикт: OK (удаление и пересчёт).

### E.5. `get_statistic()`

```sql
SELECT * FROM get_statistic();
```

Ожидается:
- Колонки: `restaurant_name`, `best_product_name`, `total_amount`, `avg_amount`, `best_user`.
- По одной строке на ресторан.
- `best_user` = `client.login` (не NULL при наличии заказов).

Факт: ASSERT подтвердил одну строку на ресторан, сумму delivered-заказов, наличие лидеров и total_amount>=avg_amount. В журнале есть три реальные строки (см. вывод ниже), после 11 генераций план показал 110 строк. Независимая сверка лидера для каждого ресторана и случайности при равенстве не выполнялась.

Вердикт: OK по перечисленным ASSERT; лидеры отдельно не перепроверены.

### E.6. `courier_salary()`

```sql
-- До
SELECT courier_id, coefficient FROM courier ORDER BY courier_id;

CALL courier_salary();

-- После
SELECT courier_id, coefficient FROM courier ORDER BY courier_id;
SELECT year, month, courier_id, amount, coefficient_used
FROM courier_pay
ORDER BY year DESC, month DESC, courier_id
LIMIT 20;
```

Ожидается:
- `courier.coefficient` пересчитан для работающих (по BR-10.2).
- У уволенных — не изменился.
- `courier_pay` содержит запись за текущий месяц.

Факт: Контрольный набор: 8 курьеров с количеством доставок 0/150/151/250/251/500/501/501 (последний уволен); начальный коэффициент 0.3. ASSERT подтвердил новые коэффициенты 0.1/0.1/0.2/0.2/0.3/0.3/0.5/0.3, начисление 30 руб. за каждый контрольный заказ (комиссия 100 × 0.3) и 8 записей выплат за текущий месяц.

Вердикт: OK.

### E.7. `courier_salary()` — повторный вызов

```sql
CALL courier_salary();
SELECT count(*) FROM courier_pay
WHERE year = extract(year from current_date)
  AND month = extract(month from current_date);
```

Ожидается: количество не изменилось (idempotency / обновление).
Факт: После двух вызовов courier_salary() осталось 120 записей выплат для 20 курьеров за шесть месяцев, ранее сохранённые amount и coefficient_used не изменились. В контрольном наборе из 8 курьеров два вызова также оставили 8 записей текущего месяца.

Вердикт: OK.

---

## F. Представление `how_much_money`

### F.1. Колонки

```sql
SELECT column_name, data_type
FROM information_schema.columns
WHERE table_schema = 'sakharov_food'
  AND table_name = 'how_much_money'
ORDER BY ordinal_position;
```

Ожидается: `year_month` (text), `sum_no_commission`, `sum_with_commission`, `commission`, `prev_commission`, `commission_diff`, `courier_pay`, `net_profit` (numeric).
Факт: В фактическом SELECT * получены все 8 колонок с требуемыми именами. Типы колонок в последнем прогоне отдельно не запрашивались; в предыдущем аудите они совпали (text и семь numeric).

Вердикт: OK по именам; типы проверены в предыдущем аудите.

### F.2. Месяцы покрыты

```sql
SELECT * FROM how_much_money ORDER BY year_month;
```

Ожидается: месяцы от первого доставленного заказа до последнего (не пропущено ни одного).
Факт: Фактический результат: шесть строк за 2026-07–2026-12. ASSERT подтвердил совпадение количества месяцев с диапазоном дат доставленных заказов.

Вердикт: OK.

### F.3. Месяцы без заказов присутствуют (BR-11.9)

```sql
SELECT year_month FROM how_much_money
WHERE sum_no_commission = 0 OR sum_no_commission IS NULL;
```

Ожидается: если в какие-то месяцы заказов не было — они есть в результате.
Факт: Отдельный сценарий с заказами в октябре и декабре 2026: ASSERT подтвердил 3 месяца, в ноябре нулевые суммы, комиссия, выплаты и прибыль.

Вердикт: OK.

### F.4. Корректность сумм

```sql
SELECT year_month,
       sum_no_commission,
       sum_with_commission,
       commission,
       prev_commission,
       commission_diff,
       courier_pay,
       net_profit
FROM how_much_money
ORDER BY year_month
LIMIT 10;
```

Ожидается:
- `commission = sum_with_commission - sum_no_commission`.
- `commission_diff = commission - prev_commission` (NULL для первого месяца).
- `net_profit = commission - courier_pay`.

Факт: ASSERT подтвердил сумму комиссий, commission = sum_with_commission - sum_no_commission, net_profit = commission - courier_pay, NULL у prev_commission в первом месяце. В сценарии пустого месяца проверены commission_diff=-100 и +100 у соседних строк. Полный фактический вывод шести строк приведён ниже.

Вердикт: OK.

---

## G. Права `inspector`

### G.1. Права на схему

```sql
SELECT
    nspname AS schema_name,
    has_schema_privilege('inspector', nspname, 'USAGE')  AS usage,
    has_schema_privilege('inspector', nspname, 'CREATE') AS create
FROM pg_namespace
WHERE nspname = 'sakharov_food';
```

Ожидается: `sakharov_food`, `true`, `true` (полный доступ).
Факт: Скрипт GRANT ALL PRIVILEGES ON SCHEMA выполнен без ошибок; отдельный SELECT has_schema_privilege для USAGE/CREATE не запускался.

Вердикт: Частично: GRANT выполнен, каталог отдельно не проверен.

### G.2. Права на таблицы

```sql
SELECT table_name, string_agg(privilege_type, ', ') AS privs
FROM information_schema.role_table_grants
WHERE grantee = 'inspector' AND table_schema = 'sakharov_food'
GROUP BY table_name;
```

Ожидается: у каждой таблицы `SELECT, INSERT, UPDATE, DELETE` (или `ALL`).
Факт: GRANT ALL PRIVILEGES ON ALL TABLES выполнен без ошибок; SELECT, INSERT, UPDATE, DELETE и TRUNCATE реально использованы под inspector. Отдельная выгрузка role_table_grants не выполнялась.

Вердикт: OK функционально; каталог отдельно не проверен.

### G.3. `information_schema` читается под `inspector`

```sql
SET ROLE inspector;
SELECT count(*) FROM information_schema.tables
WHERE table_schema = 'sakharov_food';
RESET ROLE;
```

Ожидается: 12 + N (количество таблиц).
Факт: Под inspector получено visible_tables=13; одна из строк — представление, базовых таблиц 12.

Вердикт: OK.

### G.4. `pg_catalog` читается под `inspector`

```sql
SET ROLE inspector;
SELECT count(*) FROM pg_catalog.pg_tables
WHERE schemaname = 'sakharov_food';
RESET ROLE;
```

Ожидается: 12 + N.
Факт: Под inspector получено visible_pg_tables=12.

Вердикт: OK.

### G.5. Все процедуры/функции работают под `inspector`

```sql
SET ROLE inspector;
SET search_path TO sakharov_food, exts;

CALL erase_test_data();
CALL insert_test_data(10);
CALL courier_salary();
SELECT * FROM get_statistic();
SELECT * FROM how_much_money LIMIT 5;

RESET ROLE;
```

Ожидается: без `permission denied`.
Факт: Под inspector успешно выполнены erase_test_data, insert_test_data, add_product, courier_salary, SELECT get_statistic(), SELECT how_much_money. Проверено подключение с заранее изменённым тестовым паролем после повторного grants.sql — пароль сохранён.

Вердикт: OK.

---

## H. Оптимизация `get_statistic` (BR-11.8)

### H.1. `EXPLAIN ANALYZE` — паттерн «избыточные подзапросы»

```sql
EXPLAIN ANALYZE
SELECT c.courier_id,
       (SELECT count(*) FROM "order" o WHERE o.courier_id = c.courier_id AND o.status = 'доставлен') AS cnt,
       (SELECT coalesce(sum(commission), 0) FROM "order" o WHERE o.courier_id = c.courier_id AND o.status = 'доставлен') AS commission_sum
FROM courier c;
```

Ожидается: два SubPlan, каждый — скан `"order"`. Время растёт линейно от числа курьеров.
Факт: Сравнительный EXPLAIN ANALYZE с двумя коррелированными подзапросами в этом прогоне не выполнялся. Время и план отсутствуют.

Вердикт: Не проверено.

### H.2. `EXPLAIN ANALYZE` — паттерн «один JOIN»

```sql
EXPLAIN ANALYZE
SELECT c.courier_id,
       count(o.order_id) AS cnt,
       coalesce(sum(o.commission), 0) AS commission_sum
FROM courier c
LEFT JOIN "order" o ON o.courier_id = c.courier_id AND o.status = 'доставлен'
GROUP BY c.courier_id;
```

Ожидается: один `Hash Right Join` / `Hash Left Join`, один скан `"order"`. Время меньше, чем в H.1.
Факт: Сравнительный EXPLAIN ANALYZE с JOIN в этом прогоне не выполнялся. Время и план отсутствуют.

Вердикт: Не проверено.

### H.3. Применить к `get_statistic`

```sql
EXPLAIN ANALYZE SELECT * FROM get_statistic();
```

Ожидается: без `LATERAL`, без множественных подзапросов к одной таблице, без оконных функций там, где хватает агрегата.
Факт: EXPLAIN ANALYZE SELECT * FROM get_statistic() выполнен на 110 ресторанах/550 заказах: Function Scan, actual time 4.920..4.924 ms, rows=110, loops=1; Planning Time 0.015 ms, Execution Time 4.936 ms. Внутренний план SQL-функции этим EXPLAIN не раскрыт; внутренний запрос содержит один MATERIALIZED CTE доставленных заказов и обычные агрегаты (проверка кода, не плана).

Вердикт: Частично: вызов и время подтверждены, внутренний план не проверен.

---

## I. Очистка и повторная генерация

### I.1. `erase_test_data` очищает всё

```sql
CALL erase_test_data();

SELECT 'client' AS tbl, count(*) FROM client
UNION ALL SELECT 'courier', count(*) FROM courier
UNION ALL SELECT 'product_category', count(*) FROM product_category
UNION ALL SELECT 'restaurant', count(*) FROM restaurant
UNION ALL SELECT 'address', count(*) FROM address
UNION ALL SELECT 'product', count(*) FROM product
UNION ALL SELECT 'order', count(*) FROM "order"
UNION ALL SELECT 'review', count(*) FROM review
UNION ALL SELECT 'payment', count(*) FROM payment
UNION ALL SELECT 'order_structure', count(*) FROM order_structure
UNION ALL SELECT 'client_address', count(*) FROM client_address
UNION ALL SELECT 'courier_pay', count(*) FROM courier_pay;
```

Ожидается: все 0.
Факт: После двух CALL erase_test_data() цикл по всем базовым таблицам проверил count(*)=0 через ASSERT для каждой из 12 таблиц.

Вердикт: OK.

### I.2. Повторный `erase_test_data` не падает

```sql
CALL erase_test_data();
```

Ожидается: без ошибок.
Факт: Два последовательных CALL erase_test_data() выполнены без ошибок, в том числе на пустых таблицах.

Вердикт: OK.

### I.3. После очистки `insert_test_data` снова работает

```sql
CALL insert_test_data(10);
SELECT count(*) FROM "order";
```

Ожидается: 50.
Факт: После очистки повторно вызван insert_test_data(10) и затем 10 дополнительных раз, получено 550 заказов. Также независимо после очистки проверено value=100 (500 заказов, 600 выплат) и value=1 (5 заказов, 6 выплат).

Вердикт: OK.

---

## Фактический вывод psql

Ниже неизменённый вывод последнего успешного прогона, включая контрольные строки ASSERT, реальные суммы отчёта, план вызова и версию PostgreSQL. Идентификаторы и суммы случайно генерируются, поэтому при повторном запуске могут отличаться.

```text
SET
SET
 current_user | current_database |                                                       version                                                        
--------------+------------------+----------------------------------------------------------------------------------------------------------------------
 inspector    | food_restore     | PostgreSQL 16.16 (Debian 16.16-1.pgdg13+1) on x86_64-pc-linux-gnu, compiled by gcc (Debian 14.2.0-19) 14.2.0, 64-bit
(1 row)

CALL
CALL
DO
CALL
DO
               result                
-------------------------------------
 FOOD-102: first call, row counts OK
(1 row)

CALL
DO
                            result                             
---------------------------------------------------------------
 FOOD-102: repeat, links, sums, dates, ratings and salaries OK
(1 row)

DO
                                        result                                        
--------------------------------------------------------------------------------------
 FOOD-101/104/105: order without courier, FK/CHECK, payment and rating transitions OK
(1 row)

DO
                    result                     
-----------------------------------------------
 FOOD-106/108: totals and calendar coverage OK
(1 row)

SELECT 120
CALL
CALL
DO
DROP TABLE
                  result                  
------------------------------------------
 FOOD-107: repeated salary calculation OK
(1 row)

 visible_tables 
----------------
             13
(1 row)

 visible_pg_tables 
-------------------
                12
(1 row)

 restaurant_name | best_product_name | total_amount |      avg_amount       |                 best_user                 
-----------------+-------------------+--------------+-----------------------+-------------------------------------------
 Кафе 3          | Лапша             |     25943.50 | 6485.8750000000000000 | client_e9ecf370a2d14fc5a25e8c879e5ee828_2
 Кафе 1          | Паста             |     24334.75 | 4866.9500000000000000 | client_01e3d334950e4745a95e6274f0d7c27e_8
 Кафе 2          | Бургер            |     17627.50 | 4406.8750000000000000 | client_01e3d334950e4745a95e6274f0d7c27e_1
(3 rows)

 year_month | sum_no_commission | sum_with_commission | commission | prev_commission | commission_diff | courier_pay | net_profit 
------------+-------------------+---------------------+------------+-----------------+-----------------+-------------+------------
 2026-07    |          79064.50 |            86970.95 |    7906.45 |                 |                 |      790.68 |    7115.77
 2026-08    |          39180.50 |            43098.55 |    3918.05 |         7906.45 |        -3988.40 |      391.82 |    3526.23
 2026-09    |          40816.50 |            44898.15 |    4081.65 |         3918.05 |          163.60 |      408.20 |    3673.45
 2026-10    |          42344.50 |            46578.95 |    4234.45 |         4081.65 |          152.80 |      423.46 |    3810.99
 2026-11    |          36889.50 |            40578.45 |    3688.95 |         4234.45 |         -545.50 |      368.91 |    3320.04
 2026-12    |          26154.00 |            28769.40 |    2615.40 |         3688.95 |        -1073.55 |      261.55 |    2353.85
(6 rows)

CALL
CALL
DO
                                 result                                 
------------------------------------------------------------------------
 FOOD-103/109: all tables empty, repeated erase and inspector access OK
(1 row)

CALL
DO
CALL
         result         
------------------------
 FOOD-102: value=100 OK
(1 row)

CALL
DO
                            result                             
---------------------------------------------------------------
 Teacher C.6/C.8/C.9: 11 calls, 550 orders, zero discrepancies
(1 row)

                                                     QUERY PLAN                                                     
--------------------------------------------------------------------------------------------------------------------
 Function Scan on get_statistic  (cost=0.25..10.25 rows=1000 width=160) (actual time=4.920..4.924 rows=110 loops=1)
 Planning Time: 0.015 ms
 Execution Time: 4.936 ms
(3 rows)

CALL
CALL
DO
CALL
        result        
----------------------
 FOOD-102: value=1 OK
(1 row)

CALL
TRUNCATE TABLE
DO
                                 result                                  
-------------------------------------------------------------------------
 FOOD-107: boundaries 0/150/151/250/251/500/501 and dismissed courier OK
(1 row)

CALL
CALL
TRUNCATE TABLE
DO
                      result                      
--------------------------------------------------
 FOOD-108: empty month and previous commission OK
(1 row)

CALL
```

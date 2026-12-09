SET search_path TO sakharov_food, public;

CREATE PROCEDURE insert_test_data(value int)
LANGUAGE plpgsql
SET search_path TO sakharov_food, pg_catalog
AS $$
DECLARE
 clients uuid[] := '{}';
 couriers uuid[] := '{}';
 categories uuid[] := '{}';
 restaurants uuid[] := '{}';
 addresses uuid[] := '{}';
 products uuid[] := '{}';
 prices numeric[] := '{}';
 assigned uuid[] := '{}';
 orders uuid[] := '{}';
 order_clients uuid[] := '{}';
 first_products uuid[] := '{}';
 first_date date := (date_trunc('month', current_date) - interval '5 months')::date;
 token text := replace(exts.uuid_generate_v4()::text,'-','');
 id uuid;
 addr uuid;
 client_idx int;
 rest_idx int;
 product_idx int;
 n_items int;
 start_idx int;
 quantities numeric[];
 qty numeric;
 amount numeric;
 total numeric;
 ts timestamp;
 delivered_at timestamp;
 st order_status;
 courier_st courier_status;
 kind review_entity_type;
 previous_kind review_entity_type;
 review_kinds review_entity_type[] := enum_range(NULL::review_entity_type);
 target uuid;
 product_names text[] := ARRAY['Пицца','Паста','Салат','Суп','Роллы','Бургер','Рис','Лапша'];
 streets text[] := ARRAY['Садовая','Лесная','Школьная','Парковая','Центральная','Молодёжная','Набережная','Полевая','Зелёная','Советская','Мира','Солнечная','Октябрьская','Заречная','Новая','Берёзовая','Луговая','Гагарина','Пушкина','Ленина'];
BEGIN
 IF value IS NULL OR value <= 0 THEN
   RAISE EXCEPTION 'value должно быть положительным';
 END IF;
 FOR i IN 1..value LOOP
   -- Повторяем только при коллизии уникального телефона.
   LOOP
     id := NULL;
     INSERT INTO client(login,password,phone_number)
     VALUES ('client_'||token||'_'||i, md5(random()::text),
             '79'||lpad(floor(random()*1000000000)::bigint::text,9,'0'))
     ON CONFLICT (phone_number) DO NOTHING RETURNING client_id INTO id;
     EXIT WHEN id IS NOT NULL;
   END LOOP;
   clients := array_append(clients,id);

   courier_st := (enum_range(NULL::courier_status))[1+floor(random()*cardinality(enum_range(NULL::courier_status)))::int];
   IF i=1 THEN courier_st := 'свободен'; END IF;
   LOOP
     id := NULL;
     INSERT INTO courier(last_name,first_name,middle_name,phone_number,status,hire_date,dismissal_date)
     VALUES ((ARRAY['Иванов','Петров','Смирнов','Кузнецов'])[1+floor(random()*4)::int],
             (ARRAY['Иван','Алексей','Дмитрий','Павел'])[1+floor(random()*4)::int],
             (ARRAY['Иванович','Сергеевич','Андреевич'])[1+floor(random()*3)::int],
             '78'||lpad(floor(random()*1000000000)::bigint::text,9,'0'),
             courier_st,first_date,CASE WHEN courier_st='уволен' THEN current_date END)
     ON CONFLICT (phone_number) DO NOTHING RETURNING courier_id INTO id;
     EXIT WHEN id IS NOT NULL;
   END LOOP;
   couriers := array_append(couriers,id);
   IF courier_st <> 'уволен' THEN assigned := array_append(assigned,id); END IF;

   INSERT INTO product_category(product_category_name)
   VALUES ('Категория '||token||' '||i) RETURNING product_category_id INTO id;
   categories := array_append(categories,id);
 END LOOP;

 FOR i IN 1..value*5 LOOP
   LOOP
     addr := NULL;
     INSERT INTO address(street,house_number,apartment_office)
     VALUES (streets[1+floor(random()*cardinality(streets))::int],
             (1+floor(random()*300)::int)::text,
             CASE WHEN random()<0.85 THEN (1+floor(random()*150)::int)::text END)
     ON CONFLICT (street,house_number,apartment_office) DO NOTHING
     RETURNING address_id INTO addr;
     EXIT WHEN addr IS NOT NULL;
   END LOOP;
   IF i <= value THEN
     INSERT INTO restaurant(restaurant_name,address_id,description,work_start,work_end,inn,ogrn,bank_account,status)
     VALUES ('Кафе '||i,addr,'Кафе с доставкой',
             time '08:00'+floor(random()*3)::int*interval '1 hour',
             time '20:00'+floor(random()*4)::int*interval '1 hour',
             lpad(floor(random()*10000000000)::bigint::text,10,'0'),
             lpad(floor(random()*10000000000000)::bigint::text,13,'0'),
             '40702'||lpad(floor(random()*1000000000000000)::bigint::text,15,'0'),
             (enum_range(NULL::restaurant_status))[1+floor(random()*cardinality(enum_range(NULL::restaurant_status)))::int])
     RETURNING restaurant_id INTO id;
     restaurants := array_append(restaurants,id);
   ELSE
     addresses := array_append(addresses,addr);
     client_idx := 1+(i-value-1)%value;
     INSERT INTO client_address VALUES (clients[client_idx],addr);
     -- Часть адресов общая для двух клиентов.
     IF value>1 AND random()<0.25 THEN
       INSERT INTO client_address VALUES (clients[1+client_idx%value],addr);
     END IF;
   END IF;
 END LOOP;

 FOR i IN 1..value*5 LOOP
   rest_idx := 1+(i-1)/5;
   amount := 500+floor(random()*501)::int;
   INSERT INTO product(product_name,product_category_id,price,restaurant_id,photo_url,status,description)
   VALUES (product_names[1+floor(random()*cardinality(product_names))::int],categories[1+floor(random()*value)::int],
           amount,restaurants[rest_idx],
           CASE WHEN random()<0.8 THEN 'https://cdn.foodexpress.ru/img/'||md5(random()::text)||'.jpg' END,
           (enum_range(NULL::product_status))[1+floor(random()*cardinality(enum_range(NULL::product_status)))::int],'Блюдо из меню')
   RETURNING product_id INTO id;
   products := array_append(products,id);
   prices := array_append(prices,amount);
 END LOOP;

 FOR i IN 1..value*5 LOOP
   rest_idx := 1+(i-1)/5;
   client_idx := 1+floor(random()*value)::int;
   addr := addresses[client_idx+value*floor(random()*4)::int];
   st := (enum_range(NULL::order_status))[1+floor(random()*cardinality(enum_range(NULL::order_status)))::int];
   IF (i-1)%5<3 THEN st := 'доставлен'; END IF;
   -- Три из пяти заказов гарантированно доставлены; для них можно оставить отзывы.
   ts := first_date::timestamp + random()*(localtimestamp-first_date::timestamp-interval '3 hours');
   -- Для тестового набора создание и доставка в одном месяце: шаблон C.8
   -- группирует по созданию, бизнес-расчёт — по фактической доставке.
   IF date_trunc('month',ts) <> date_trunc('month',ts+interval '45 minutes') THEN
     ts := date_trunc('month',ts+interval '45 minutes')-interval '2 hours';
   END IF;
   delivered_at := CASE WHEN st='доставлен' THEN ts+interval '45 minutes' END;
   -- В сгенерированном наборе курьер назначен согласно C.6. Схема при этом
   -- разрешает создать заказ без курьера, что проверяется отдельным тестом.
   id := assigned[1+floor(random()*cardinality(assigned))::int];
   n_items := 1+floor(random()*5)::int;
   quantities := '{}';
   start_idx := floor(random()*5)::int;
   amount := 0;
   FOR j IN 0..n_items-1 LOOP
     product_idx := (rest_idx-1)*5+1+(start_idx+j)%5;
     qty := (1+floor(random()*6)::int)*0.5;
     quantities := array_append(quantities,qty);
     amount := amount+prices[product_idx]*qty;
   END LOOP;
   -- Даже при одной недорогой позиции соблюдаем минимальную сумму заказа.
   WHILE amount+round(amount*0.1,2)<1000 LOOP
     quantities[1] := quantities[1]+1;
     amount := amount+prices[(rest_idx-1)*5+1+start_idx];
   END LOOP;
   total := amount+round(amount*0.1,2);
   INSERT INTO "order"(courier_id,client_id,address_id,restaurant_id,order_timestamp,delivery_timestamp,
                        order_amount,commission,total_amount,status,description)
   VALUES (id,clients[client_idx],addr,restaurants[rest_idx],ts,delivered_at,
           amount,round(amount*0.1,2),total,st,'Заказ')
   RETURNING order_id INTO id;
   orders := array_append(orders,id);
   order_clients := array_append(order_clients,clients[client_idx]);
   first_products := array_append(first_products,products[(rest_idx-1)*5+1+start_idx]);
   FOR j IN 0..n_items-1 LOOP
     product_idx := (rest_idx-1)*5+1+(start_idx+j)%5;
     INSERT INTO order_structure VALUES (id,products[product_idx],quantities[j+1]);
   END LOOP;
   -- BR-11.7 требует ровно столько же платежей, сколько заказов.
   INSERT INTO payment(order_id,payment_type,amount,transaction_id,transaction_timestamp,status)
   VALUES (id,(enum_range(NULL::payment_type))[1+floor(random()*cardinality(enum_range(NULL::payment_type)))::int],total,
           'tr_'||token||'_'||i,ts,'успех'::payment_status);
 END LOOP;

 FOR i IN 1..value*5 LOOP
   rest_idx := 1+(i-1)/5;
   -- 2 + 2 + 1 отзыва на первые три доставленных заказа каждого ресторана.
   product_idx := (rest_idx-1)*5+1+((i-1)%5)/2;
   IF ((i-1)%5)%2=0 THEN
     kind := review_kinds[1+floor(random()*cardinality(review_kinds))::int];
   ELSE
     kind := (array_remove(review_kinds,previous_kind))[1+floor(random()*(cardinality(review_kinds)-1))::int];
   END IF;
   previous_kind := kind;
   target := CASE kind WHEN 'блюдо' THEN first_products[product_idx]
                       WHEN 'ресторан' THEN restaurants[rest_idx]
                       ELSE orders[product_idx] END;
   SELECT delivery_timestamp+interval '30 minutes' INTO ts FROM "order" WHERE order_id=orders[product_idx];
   INSERT INTO review(client_id,review_timestamp,entity_id,entity_type,order_id,description,photo_url,rating)
   VALUES (order_clients[product_idx],ts,target,kind,orders[product_idx],'Отзыв о заказе',
           CASE WHEN random()<0.2 THEN 'https://cdn.foodexpress.ru/img/'||md5(random()::text)||'.jpg' END,
           1+floor(random()*5)::int);
 END LOOP;

 -- Один агрегат по доставкам новых курьеров; отсутствующие месяцы дают 0.
 WITH months AS (
   SELECT m::date AS month_start FROM generate_series(first_date,date_trunc('month',current_date)::date,interval '1 month') m
 ), delivered AS (
   SELECT courier_id,date_trunc('month',delivery_timestamp)::date AS month_start,
          count(*) AS cnt,sum(commission) AS fees
   FROM "order" WHERE status='доставлен' AND courier_id=ANY(couriers)
   GROUP BY 1,2
 ), history AS (
   SELECT c.courier_id,m.month_start,coalesce(d.cnt,0) AS cnt,coalesce(d.fees,0) AS fees
   FROM unnest(couriers) c(courier_id) CROSS JOIN months m
   LEFT JOIN delivered d ON d.courier_id=c.courier_id AND d.month_start=m.month_start
 ), coefficients AS (
   SELECT *, CASE WHEN lag(cnt,1,0) OVER w<=150 THEN 0.1
                  WHEN lag(cnt,1,0) OVER w<=250 THEN 0.2
                  WHEN lag(cnt,1,0) OVER w<=500 THEN 0.3 ELSE 0.5 END AS coeff
   FROM history WINDOW w AS (PARTITION BY courier_id ORDER BY month_start)
 )
 INSERT INTO courier_pay(year,month,courier_id,amount,coefficient_used)
 SELECT extract(year from month_start)::int,extract(month from month_start)::int,courier_id,round(fees*coeff,2),coeff
 FROM coefficients;

 UPDATE courier c SET coefficient=CASE WHEN x.cnt<=150 THEN 0.1 WHEN x.cnt<=250 THEN 0.2
                                     WHEN x.cnt<=500 THEN 0.3 ELSE 0.5 END
 FROM (SELECT a.courier_id,count(o.order_id) AS cnt
       FROM unnest(assigned) a(courier_id)
       LEFT JOIN "order" o ON o.courier_id=a.courier_id AND o.status='доставлен'
           AND o.delivery_timestamp>=date_trunc('month',current_date)
       GROUP BY a.courier_id) x
 WHERE c.courier_id=x.courier_id;
END $$;

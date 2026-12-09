SET search_path TO sakharov_food, public;

-- Пересчёт рейтинга при изменении отзывов.
CREATE FUNCTION rating_change()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO sakharov_food, pg_catalog
AS $$
BEGIN
    IF TG_OP = 'DELETE' OR (TG_OP = 'UPDATE' AND (OLD.entity_type, OLD.entity_id) IS DISTINCT FROM (NEW.entity_type, NEW.entity_id)) THEN
        IF OLD.entity_type = 'блюдо' THEN
            UPDATE product
            SET rating = (SELECT AVG(rating) FROM review
                          WHERE entity_type = 'блюдо' AND entity_id = OLD.entity_id)
            WHERE product_id = OLD.entity_id;
        ELSIF OLD.entity_type = 'ресторан' THEN
            UPDATE restaurant
            SET rating = (SELECT AVG(rating) FROM review
                          WHERE entity_type = 'ресторан' AND entity_id = OLD.entity_id)
            WHERE restaurant_id = OLD.entity_id;
        END IF;
    END IF;

    IF TG_OP = 'INSERT' OR (TG_OP = 'UPDATE' AND (OLD.entity_type, OLD.entity_id, OLD.rating) IS DISTINCT FROM (NEW.entity_type, NEW.entity_id, NEW.rating)) THEN
        IF NEW.entity_type = 'блюдо' THEN
            UPDATE product
            SET rating = (SELECT AVG(rating) FROM review
                          WHERE entity_type = 'блюдо' AND entity_id = NEW.entity_id)
            WHERE product_id = NEW.entity_id;
        ELSIF NEW.entity_type = 'ресторан' THEN
            UPDATE restaurant
            SET rating = (SELECT AVG(rating) FROM review
                          WHERE entity_type = 'ресторан' AND entity_id = NEW.entity_id)
            WHERE restaurant_id = NEW.entity_id;
        END IF;
    END IF;
    RETURN NULL;
END;
$$;

CREATE TRIGGER review_rating
AFTER INSERT OR UPDATE OR DELETE ON review
FOR EACH ROW EXECUTE FUNCTION rating_change();

-- Добавление нового блюда.
CREATE PROCEDURE add_product(
    p_name varchar,
    p_product_category_id uuid,
    p_price numeric,
    p_restaurant_id uuid,
    p_rating numeric,
    p_status product_status,
    p_description text,
    p_photo_url text DEFAULT NULL
)
LANGUAGE plpgsql
SET search_path TO sakharov_food, pg_catalog
AS $$
BEGIN
    INSERT INTO product (product_name, product_category_id, price,
                         restaurant_id, photo_url, rating, status, description)
    VALUES (p_name, p_product_category_id, p_price,
            p_restaurant_id, p_photo_url, p_rating, p_status, p_description);
END;
$$;

-- Удаление записей без удаления самих таблиц.
CREATE PROCEDURE erase_test_data()
LANGUAGE plpgsql
SET search_path TO sakharov_food, pg_catalog
AS $$
BEGIN
    TRUNCATE TABLE review, payment, order_structure, courier_pay,
                   "order", product, restaurant, client_address,
                   address, client, courier, product_category;
END;
$$;

-- Расчёт зарплаты по каждому курьеру за текущий месяц.
CREATE PROCEDURE courier_salary()
LANGUAGE plpgsql
SET search_path TO sakharov_food, pg_catalog
AS $$
DECLARE
    c record;
    delivered_count integer;
    total_commission numeric;
    new_coefficient numeric;
BEGIN
    FOR c IN SELECT cr.courier_id, COALESCE(cp.coefficient_used,cr.coefficient) AS coefficient, cr.status
             FROM courier cr LEFT JOIN courier_pay cp ON cp.courier_id=cr.courier_id
             AND cp.year=EXTRACT(YEAR FROM CURRENT_DATE)::int
             AND cp.month=EXTRACT(MONTH FROM CURRENT_DATE)::int LOOP
        SELECT COUNT(*), COALESCE(SUM(commission), 0)
        INTO delivered_count, total_commission
        FROM "order"
        WHERE courier_id = c.courier_id
          AND status = 'доставлен'
          AND delivery_timestamp >= date_trunc('month', CURRENT_DATE)
          AND delivery_timestamp < date_trunc('month', CURRENT_DATE) + INTERVAL '1 month';

        INSERT INTO courier_pay (year, month, courier_id, amount, coefficient_used)
        VALUES (EXTRACT(YEAR FROM CURRENT_DATE)::int,
                EXTRACT(MONTH FROM CURRENT_DATE)::int,
                c.courier_id,
                ROUND(total_commission * c.coefficient, 2),
                c.coefficient)
        ON CONFLICT (year, month, courier_id)
        DO UPDATE SET amount = EXCLUDED.amount,
                      coefficient_used = EXCLUDED.coefficient_used;

        IF delivered_count <= 150 THEN
            new_coefficient := 0.1;
        ELSIF delivered_count <= 250 THEN
            new_coefficient := 0.2;
        ELSIF delivered_count <= 500 THEN
            new_coefficient := 0.3;
        ELSE
            new_coefficient := 0.5;
        END IF;

        IF c.status <> 'уволен' THEN
            UPDATE courier SET coefficient = new_coefficient
            WHERE courier_id = c.courier_id;
        END IF;
    END LOOP;
END;
$$;


CREATE FUNCTION get_statistic()
RETURNS TABLE (restaurant_name varchar, best_product_name varchar,
               total_amount numeric, avg_amount numeric, best_user varchar)
LANGUAGE sql VOLATILE
SET search_path TO sakharov_food, pg_catalog
AS $$
 WITH delivered AS MATERIALIZED (
   SELECT order_id, restaurant_id, client_id, total_amount
   FROM "order" WHERE status = 'доставлен'
 ), amounts AS (
   SELECT restaurant_id, sum(total_amount) AS total, avg(total_amount) AS average
   FROM delivered GROUP BY restaurant_id
 ), product_counts AS (
   SELECT d.restaurant_id, s.product_id, sum(s.quantity) AS quantity
   FROM delivered d JOIN order_structure s USING (order_id)
   GROUP BY d.restaurant_id, s.product_id
 ), best_products AS (
   SELECT DISTINCT ON (restaurant_id) restaurant_id, product_id
   FROM product_counts ORDER BY restaurant_id, quantity DESC, random()
 ), user_counts AS (
   SELECT restaurant_id, client_id, count(*) AS orders_count
   FROM delivered GROUP BY restaurant_id, client_id
 ), best_users AS (
   SELECT DISTINCT ON (restaurant_id) restaurant_id, client_id
   FROM user_counts ORDER BY restaurant_id, orders_count DESC, random()
 )
 SELECT r.restaurant_name, p.product_name, coalesce(a.total,0), a.average, c.login
 FROM restaurant r LEFT JOIN amounts a USING (restaurant_id)
 LEFT JOIN best_products bp USING (restaurant_id)
 LEFT JOIN product p ON p.product_id=bp.product_id
 LEFT JOIN best_users bu ON bu.restaurant_id=r.restaurant_id
 LEFT JOIN client c ON c.client_id=bu.client_id;
$$;

CREATE VIEW how_much_money AS
WITH RECURSIVE monthly_orders AS (
 SELECT date_trunc('month',delivery_timestamp)::date AS month_start,
        sum(order_amount) AS without_fee, sum(total_amount) AS with_fee
 FROM "order" WHERE status='доставлен' GROUP BY 1
), bounds AS (
 SELECT min(month_start) AS first_month, max(month_start) AS last_month FROM monthly_orders
), months(month_start) AS (
 SELECT first_month FROM bounds WHERE first_month IS NOT NULL
 UNION ALL
 SELECT (m.month_start+interval '1 month')::date
 FROM months m CROSS JOIN bounds b WHERE m.month_start < b.last_month
), salaries AS (
 SELECT make_date(year,month,1) AS month_start, sum(amount) AS paid
 FROM courier_pay GROUP BY 1
), sums AS (
 SELECT m.month_start, coalesce(o.without_fee,0) AS sum_no_commission,
        coalesce(o.with_fee,0) AS sum_with_commission,
        coalesce(o.with_fee,0)-coalesce(o.without_fee,0) AS commission,
        coalesce(s.paid,0) AS courier_pay
 FROM months m LEFT JOIN monthly_orders o USING (month_start)
 LEFT JOIN salaries s USING (month_start)
), previous AS (
 SELECT *, lag(commission) OVER (ORDER BY month_start) AS prev_commission FROM sums
)
SELECT to_char(month_start,'YYYY-MM') AS year_month,
       sum_no_commission, sum_with_commission, commission, prev_commission,
       commission-prev_commission AS commission_diff, courier_pay,
       commission-courier_pay AS net_profit
FROM previous ORDER BY month_start;

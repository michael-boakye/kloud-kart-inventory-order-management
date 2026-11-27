-- ============================================================
-- KLOUD KART — EVIDENCE 01
-- SOURCE INVENTORY AND DATA QUALITY
-- ============================================================
-- Purpose:
-- Record the principal checks used to assess the six source
-- tables before implementing the inventory and reporting solution.
--
-- Database: kloudkart
-- PostgreSQL: 18.7
--
-- IMPORTANT:
-- This file contains read-only SELECT statements.
-- It does not modify source records or database structure.
-- ============================================================


-- ------------------------------------------------------------
-- 1. SOURCE TABLE ROW COUNTS
-- ------------------------------------------------------------
-- Confirms the volume of data loaded into each source table.

SELECT 'categories' AS table_name, COUNT(*) AS row_count
FROM public.categories
UNION ALL
SELECT 'customers', COUNT(*) FROM public.customers
UNION ALL
SELECT 'products', COUNT(*) FROM public.products
UNION ALL
SELECT 'orders', COUNT(*) FROM public.orders
UNION ALL
SELECT 'order_items', COUNT(*) FROM public.order_items
UNION ALL
SELECT 'inventory_log', COUNT(*) FROM public.inventory_log
ORDER BY table_name;


-- ------------------------------------------------------------
-- 2. SCHEMA CONSTRAINTS AND INDEXES
-- ------------------------------------------------------------
-- Identifies the constraints and indexes available to protect
-- data integrity and support query performance.

SELECT
    tc.table_name,
    tc.constraint_name,
    tc.constraint_type
FROM information_schema.table_constraints AS tc
WHERE tc.table_schema = 'public'
  AND tc.table_name IN (
      'categories', 'customers', 'products',
      'orders', 'order_items', 'inventory_log'
  )
ORDER BY tc.table_name, tc.constraint_type, tc.constraint_name;

SELECT
    tablename,
    indexname,
    indexdef
FROM pg_indexes
WHERE schemaname = 'public'
  AND tablename IN (
      'categories', 'customers', 'products',
      'orders', 'order_items', 'inventory_log'
  )
ORDER BY tablename, indexname;


-- ------------------------------------------------------------
-- 3. PRODUCT AND STOCK QUALITY
-- ------------------------------------------------------------
-- Checks missing product information, category assignments,
-- negative stock, zero stock and low-stock quantities.
-- Low stock is defined as five units or fewer.

SELECT
    COUNT(*) AS total_products,
    COUNT(*) FILTER (WHERE product_name IS NULL) AS missing_names,
    COUNT(*) FILTER (WHERE price IS NULL) AS missing_prices,
    COUNT(*) FILTER (WHERE stock_quantity IS NULL) AS missing_stock,
    COUNT(*) FILTER (WHERE category_id IS NULL) AS unassigned_categories,
    COUNT(*) FILTER (WHERE stock_quantity < 0) AS negative_stock_products,
    COUNT(*) FILTER (WHERE stock_quantity = 0) AS zero_stock_products,
    COUNT(*) FILTER (WHERE stock_quantity BETWEEN 1 AND 5) AS stock_1_to_5,
    COUNT(*) FILTER (WHERE stock_quantity <= 5) AS low_stock_products
FROM public.products;

SELECT
    stock_band,
    COUNT(*) AS product_count
FROM (
    SELECT
        CASE
            WHEN stock_quantity < 0 THEN 'Negative'
            WHEN stock_quantity = 0 THEN 'Zero'
            WHEN stock_quantity BETWEEN 1 AND 5 THEN '1-5'
            WHEN stock_quantity BETWEEN 6 AND 10 THEN '6-10'
            WHEN stock_quantity BETWEEN 11 AND 20 THEN '11-20'
            WHEN stock_quantity BETWEEN 21 AND 50 THEN '21-50'
            ELSE 'Above 50'
        END AS stock_band,
        CASE
            WHEN stock_quantity < 0 THEN 1
            WHEN stock_quantity = 0 THEN 2
            WHEN stock_quantity BETWEEN 1 AND 5 THEN 3
            WHEN stock_quantity BETWEEN 6 AND 10 THEN 4
            WHEN stock_quantity BETWEEN 11 AND 20 THEN 5
            WHEN stock_quantity BETWEEN 21 AND 50 THEN 6
            ELSE 7
        END AS sort_order
    FROM public.products
) AS stock_bands
GROUP BY stock_band, sort_order
ORDER BY sort_order;


-- ------------------------------------------------------------
-- 4. ORDER QUALITY AND STATUS CONSISTENCY
-- ------------------------------------------------------------
-- Checks required order fields and the raw status values.
-- The raw source statuses are not changed by this diagnosis.

SELECT
    COUNT(*) AS total_orders,
    COUNT(*) FILTER (WHERE customer_id IS NULL) AS missing_customer_ids,
    COUNT(*) FILTER (WHERE order_date IS NULL) AS missing_order_dates,
    COUNT(*) FILTER (WHERE status IS NULL) AS missing_statuses,
    COUNT(*) FILTER (WHERE total_amount IS NULL) AS missing_totals,
    COUNT(*) FILTER (WHERE total_amount < 0) AS negative_totals,
    COUNT(*) FILTER (WHERE total_amount = 0) AS zero_totals
FROM public.orders;

SELECT
    status AS raw_status,
    COUNT(*) AS order_count
FROM public.orders
GROUP BY status
ORDER BY order_count DESC, raw_status;

SELECT
    LOWER(TRIM(status)) AS normalised_status,
    COUNT(*) AS order_count
FROM public.orders
GROUP BY LOWER(TRIM(status))
ORDER BY order_count DESC;


-- ------------------------------------------------------------
-- 5. ORDER CUSTOMER REFERENCES
-- ------------------------------------------------------------
-- Counts unmatched customer references across all order statuses.
-- The spending-report subset is checked separately in
-- 02_business_reconciliation.sql.
-- This check counts all unmatched orders, regardless of status.

SELECT
    COUNT(*) AS unmatched_order_rows,
    COUNT(DISTINCT o.customer_id) AS distinct_missing_customer_ids
FROM public.orders AS o
LEFT JOIN public.customers AS c
    ON c.customer_id = o.customer_id
WHERE c.customer_id IS NULL;


-- ------------------------------------------------------------
-- 6. ORDER ITEM QUALITY AND REFERENCES
-- ------------------------------------------------------------
-- Checks invalid quantities, missing prices, missing order
-- references and missing product references.

SELECT
    COUNT(*) AS total_order_item_rows,
    COUNT(*) FILTER (WHERE quantity IS NULL OR quantity <= 0)
        AS invalid_quantity_rows,
    COUNT(*) FILTER (WHERE unit_price IS NULL)
        AS missing_unit_price_rows,
    COUNT(*) FILTER (WHERE unit_price < 0)
        AS negative_unit_price_rows
FROM public.order_items;

SELECT
    COUNT(*) AS orphan_order_item_rows,
    COUNT(DISTINCT oi.order_id) AS distinct_missing_order_ids
FROM public.order_items AS oi
LEFT JOIN public.orders AS o
    ON o.order_id = oi.order_id
WHERE o.order_id IS NULL;

SELECT
    COUNT(*) AS orphan_product_item_rows,
    COUNT(DISTINCT oi.product_id) AS distinct_missing_product_ids
FROM public.order_items AS oi
LEFT JOIN public.products AS p
    ON p.product_id = oi.product_id
WHERE p.product_id IS NULL;

SELECT
    COUNT(*) AS orders_without_item_rows
FROM public.orders AS o
WHERE NOT EXISTS (
    SELECT 1
    FROM public.order_items AS oi
    WHERE oi.order_id = o.order_id
);


-- ------------------------------------------------------------
-- 7. CATEGORY HIERARCHY INTEGRITY
-- ------------------------------------------------------------
-- Identifies categories with missing parents and direct
-- two-category cycles in the parent-child relationship.

SELECT
    c.category_id,
    c.category_name,
    c.parent_id
FROM public.categories AS c
LEFT JOIN public.categories AS parent
    ON parent.category_id = c.parent_id
WHERE c.parent_id IS NOT NULL
  AND parent.category_id IS NULL
ORDER BY c.category_id;

SELECT
    child.category_id AS category_id,
    child.category_name AS category_name,
    child.parent_id
FROM public.categories AS child
JOIN public.categories AS parent
    ON parent.category_id = child.parent_id
WHERE parent.parent_id = child.category_id
ORDER BY child.category_id;

SELECT
    COUNT(*) AS total_categories,
    COUNT(*) FILTER (WHERE parent_id IS NULL) AS root_categories
FROM public.categories;


-- ------------------------------------------------------------
-- 8. INVENTORY LOG QUALITY AND REFERENCES
-- ------------------------------------------------------------
-- Checks missing movement fields, blank notes and product
-- references that do not match an existing product.

SELECT
    COUNT(*) AS total_inventory_log_rows,
    COUNT(*) FILTER (WHERE product_id IS NULL) AS missing_product_ids,
    COUNT(*) FILTER (WHERE change_qty IS NULL) AS missing_quantities,
    COUNT(*) FILTER (WHERE reason IS NULL) AS missing_reasons,
    COUNT(*) FILTER (WHERE created_at IS NULL) AS missing_timestamps,
    COUNT(*) FILTER (
        WHERE note IS NULL OR BTRIM(note) = ''
    ) AS blank_notes
FROM public.inventory_log;

SELECT
    COUNT(*) AS orphan_inventory_log_rows,
    COUNT(DISTINCT il.product_id) AS distinct_missing_product_ids
FROM public.inventory_log AS il
LEFT JOIN public.products AS p
    ON p.product_id = il.product_id
WHERE p.product_id IS NULL;

SELECT
    reason,
    COUNT(*) AS movement_count,
    SUM(change_qty) AS net_quantity_change
FROM public.inventory_log
GROUP BY reason
ORDER BY movement_count DESC;


-- ------------------------------------------------------------
-- ------------------------------------------------------------
-- 9. CUSTOMER DATA QUALITY
-- ------------------------------------------------------------
-- Checks missing customer details and summarises repeated
-- normalised email values without displaying personal addresses.
-- Repeated emails are not proof of duplicate people.

SELECT
    COUNT(*) AS total_customers,
    COUNT(*) FILTER (WHERE full_name IS NULL OR BTRIM(full_name) = '')
        AS missing_names,
    COUNT(*) FILTER (WHERE email IS NULL OR BTRIM(email) = '')
        AS missing_emails,
    COUNT(*) FILTER (WHERE phone IS NULL OR BTRIM(phone) = '')
        AS missing_phone_numbers,
    COUNT(*) FILTER (WHERE city IS NULL OR BTRIM(city) = '')
        AS missing_cities
FROM public.customers;

WITH duplicate_emails AS (
    SELECT
        LOWER(BTRIM(email)) AS normalised_email,
        COUNT(*) AS customer_records
    FROM public.customers
    WHERE email IS NOT NULL
      AND BTRIM(email) <> ''
    GROUP BY LOWER(BTRIM(email))
    HAVING COUNT(*) > 1
)
SELECT
    COUNT(*) AS duplicate_email_groups,
    SUM(customer_records) AS customer_records_in_groups,
    SUM(customer_records - 1) AS excess_records,
    MAX(customer_records) AS largest_group_size
FROM duplicate_emails;

-- 10. SOURCE DATE RANGES
-- ------------------------------------------------------------
-- Establishes the actual date coverage of the source records.
-- These dates are important when interpreting historical reports.

SELECT
    'orders' AS source_table,
    MIN(order_date) AS earliest_timestamp,
    MAX(order_date) AS latest_timestamp
FROM public.orders

UNION ALL

SELECT
    'inventory_log',
    MIN(created_at),
    MAX(created_at)
FROM public.inventory_log;


-- ============================================================
-- END OF EVIDENCE 01
-- ============================================================

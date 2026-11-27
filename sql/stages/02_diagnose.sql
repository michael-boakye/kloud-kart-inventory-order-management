-- ============================================================
-- STAGE 2: DATA INTEGRITY DIAGNOSIS
-- Kloud Kart Inventory and Order Management
-- ============================================================
--
-- PURPOSE:
-- Identify and quantify data-quality risks in the six
-- supplied source tables.
--
-- IMPORTANT:
-- READ-ONLY. No source records are modified.
--
-- Interpretation:
-- An exception is evidence for investigation, not automatic
-- proof of financial loss or incorrect business activity.
--
-- ============================================================

\set ON_ERROR_STOP on
\timing on

-- ------------------------------------------------------------
-- 1. INVENTORY AND PRODUCT INTEGRITY
-- ------------------------------------------------------------

SELECT
    'Product inventory profile' AS diagnostic,
    COUNT(*) AS total_products,
    COUNT(*) FILTER (
        WHERE product_name IS NULL OR TRIM(product_name) = ''
    ) AS missing_names,
    COUNT(*) FILTER (WHERE price IS NULL) AS missing_prices,
    COUNT(*) FILTER (WHERE price < 0) AS negative_prices,
    COUNT(*) FILTER (WHERE stock_quantity IS NULL) AS missing_stock,
    COUNT(*) FILTER (WHERE stock_quantity < 0) AS negative_stock,
    COUNT(*) FILTER (WHERE category_id IS NULL) AS unassigned_categories
FROM products;

-- Negative stock is a high-priority operational exception.
SELECT
    product_id,
    product_name,
    category_id,
    stock_quantity
FROM products
WHERE stock_quantity < 0
ORDER BY stock_quantity, product_id;

-- Products whose category reference cannot be resolved.
SELECT
    p.product_id,
    p.product_name,
    p.category_id
FROM products p
LEFT JOIN categories c
    ON c.category_id = p.category_id
WHERE p.category_id IS NOT NULL
  AND c.category_id IS NULL
ORDER BY p.product_id;

-- Stock distribution: helps distinguish zero stock from
-- negative stock and ordinary low-stock conditions.
SELECT
    stock_band,
    product_count
FROM (
    SELECT
        CASE
            WHEN stock_quantity IS NULL THEN 'Missing'
            WHEN stock_quantity < 0 THEN 'Negative'
            WHEN stock_quantity = 0 THEN 'Zero'
            WHEN stock_quantity BETWEEN 1 AND 5 THEN '1 to 5'
            WHEN stock_quantity BETWEEN 6 AND 10 THEN '6 to 10'
            WHEN stock_quantity BETWEEN 11 AND 20 THEN '11 to 20'
            WHEN stock_quantity BETWEEN 21 AND 50 THEN '21 to 50'
            ELSE 'Above 50'
        END AS stock_band,
        CASE
            WHEN stock_quantity IS NULL THEN 1
            WHEN stock_quantity < 0 THEN 2
            WHEN stock_quantity = 0 THEN 3
            WHEN stock_quantity BETWEEN 1 AND 5 THEN 4
            WHEN stock_quantity BETWEEN 6 AND 10 THEN 5
            WHEN stock_quantity BETWEEN 11 AND 20 THEN 6
            WHEN stock_quantity BETWEEN 21 AND 50 THEN 7
            ELSE 8
        END AS sort_order,
        COUNT(*) AS product_count
    FROM products
    GROUP BY 1, 2
) distribution
ORDER BY sort_order;

-- ------------------------------------------------------------
-- 2. ORDER STATUS AND HEADER INTEGRITY
-- ------------------------------------------------------------

SELECT
    LOWER(TRIM(status)) AS normalised_status,
    COUNT(*) AS order_count
FROM orders
GROUP BY LOWER(TRIM(status))
ORDER BY order_count DESC, normalised_status;

-- Preserve the original status values for diagnosis.
SELECT
    status AS original_status,
    COUNT(*) AS order_count
FROM orders
GROUP BY status
ORDER BY order_count DESC, original_status;

SELECT
    COUNT(*) AS total_orders,
    COUNT(*) FILTER (WHERE customer_id IS NULL) AS missing_customer_id,
    COUNT(*) FILTER (WHERE order_date IS NULL) AS missing_order_date,
    COUNT(*) FILTER (WHERE status IS NULL OR TRIM(status) = '') AS missing_status,
    COUNT(*) FILTER (WHERE total_amount IS NULL) AS missing_total,
    COUNT(*) FILTER (WHERE total_amount < 0) AS negative_total,
    COUNT(*) FILTER (WHERE total_amount = 0) AS zero_total
FROM orders;

-- Qualifying orders whose customer references are missing.
SELECT
    COUNT(*) AS unmatched_qualifying_orders,
    COUNT(DISTINCT o.customer_id) AS distinct_unmatched_customer_ids,
    COALESCE(SUM(o.total_amount), 0)::NUMERIC(14,2)
        AS unmatched_order_value
FROM orders o
LEFT JOIN customers c
    ON c.customer_id = o.customer_id
WHERE LOWER(TRIM(o.status))
      IN ('complete', 'completed', 'shipped')
  AND c.customer_id IS NULL;

-- ------------------------------------------------------------
-- 3. ORDER-ITEM INTEGRITY
-- ------------------------------------------------------------

SELECT
    COUNT(*) AS total_order_items,
    COUNT(*) FILTER (
        WHERE quantity IS NULL OR quantity <= 0
    ) AS invalid_quantities,
    COUNT(*) FILTER (
        WHERE unit_price IS NULL
    ) AS missing_unit_prices,
    COUNT(*) FILTER (
        WHERE unit_price < 0
    ) AS negative_unit_prices
FROM order_items;

-- Order items pointing to orders that do not exist.
SELECT
    COUNT(*) AS orphan_order_items,
    COUNT(DISTINCT oi.order_id) AS missing_order_ids
FROM order_items oi
LEFT JOIN orders o
    ON o.order_id = oi.order_id
WHERE o.order_id IS NULL;

-- Order items pointing to products that do not exist.
SELECT
    COUNT(*) AS orphan_product_items,
    COUNT(DISTINCT oi.product_id) AS missing_product_ids
FROM order_items oi
LEFT JOIN products p
    ON p.product_id = oi.product_id
WHERE p.product_id IS NULL;

-- Orders without any order-item records.
SELECT
    COUNT(*) AS orders_without_items
FROM orders o
LEFT JOIN order_items oi
    ON oi.order_id = o.order_id
WHERE oi.order_item_id IS NULL;

-- Compare application-written order totals with the value
-- reconstructed from available order-item records.
-- NULL unit prices are counted separately and are not silently
-- treated as known prices.
WITH line_totals AS (
    SELECT
        order_id,
        COUNT(*) AS line_count,
        COUNT(*) FILTER (
            WHERE unit_price IS NULL
        ) AS lines_missing_price,
        SUM(quantity * unit_price) AS calculated_total
    FROM order_items
    GROUP BY order_id
)
SELECT
    COUNT(*) FILTER (
        WHERE o.total_amount IS DISTINCT FROM lt.calculated_total
          AND COALESCE(lt.lines_missing_price, 0) = 0
    ) AS orders_with_total_mismatch,
    COUNT(*) FILTER (
        WHERE COALESCE(lt.lines_missing_price, 0) > 0
    ) AS orders_with_missing_line_prices,
    COUNT(*) FILTER (
        WHERE lt.order_id IS NULL
    ) AS orders_without_item_rows,
    COALESCE(
        SUM(ABS(o.total_amount - lt.calculated_total)) FILTER (
            WHERE o.total_amount IS DISTINCT FROM lt.calculated_total
              AND COALESCE(lt.lines_missing_price, 0) = 0
        ),
        0
    )::NUMERIC(16,2) AS sum_absolute_differences
FROM orders o
LEFT JOIN line_totals lt
    ON lt.order_id = o.order_id;

-- Detail of mismatched order totals.
WITH line_totals AS (
    SELECT
        order_id,
        COUNT(*) AS line_count,
        COUNT(*) FILTER (
            WHERE unit_price IS NULL
        ) AS lines_missing_price,
        SUM(quantity * unit_price) AS calculated_total
    FROM order_items
    GROUP BY order_id
)
SELECT
    o.order_id,
    o.customer_id,
    o.status,
    o.total_amount AS recorded_order_total,
    lt.calculated_total AS reconstructed_line_total,
    o.total_amount - lt.calculated_total AS difference,
    lt.line_count,
    lt.lines_missing_price
FROM orders o
JOIN line_totals lt
    ON lt.order_id = o.order_id
WHERE lt.lines_missing_price = 0
  AND o.total_amount IS DISTINCT FROM lt.calculated_total
ORDER BY ABS(o.total_amount - lt.calculated_total) DESC,
         o.order_id
LIMIT 50;

-- ------------------------------------------------------------
-- 4. CATEGORY HIERARCHY INTEGRITY
-- ------------------------------------------------------------

SELECT
    COUNT(*) AS total_categories,
    COUNT(*) FILTER (WHERE parent_id IS NULL) AS root_categories,
    COUNT(*) FILTER (WHERE category_name IS NULL OR TRIM(category_name) = '')
        AS missing_category_names
FROM categories;

-- Categories whose parent does not exist.
SELECT
    c.category_id,
    c.category_name,
    c.parent_id AS missing_parent_id
FROM categories c
LEFT JOIN categories p
    ON p.category_id = c.parent_id
WHERE c.parent_id IS NOT NULL
  AND p.category_id IS NULL
ORDER BY c.category_id;

-- Detect cycles by following each category's parent chain.
-- The path guard stops recursion when a category is revisited.
WITH RECURSIVE parent_walk AS (
    SELECT
        c.category_id AS start_id,
        c.category_name AS start_name,
        c.parent_id AS current_id,
        ARRAY[c.category_id] AS visited_path,
        FALSE AS cycle_detected
    FROM categories c
    WHERE c.parent_id IS NOT NULL

    UNION ALL

    SELECT
        w.start_id,
        w.start_name,
        parent.parent_id,
        w.visited_path || parent.category_id,
        parent.category_id = ANY(w.visited_path)
    FROM parent_walk w
    JOIN categories parent
        ON parent.category_id = w.current_id
    WHERE NOT w.cycle_detected
      AND w.current_id IS NOT NULL
)
SELECT DISTINCT
    start_id,
    start_name,
    visited_path AS category_path
FROM parent_walk
WHERE cycle_detected
ORDER BY start_id;

-- ------------------------------------------------------------
-- 5. INVENTORY MOVEMENT HISTORY
-- ------------------------------------------------------------

SELECT
    COUNT(*) AS total_inventory_logs,
    COUNT(*) FILTER (WHERE product_id IS NULL) AS missing_product_ids,
    COUNT(*) FILTER (WHERE change_qty IS NULL) AS missing_quantities,
    COUNT(*) FILTER (WHERE reason IS NULL OR TRIM(reason) = '')
        AS missing_reasons,
    COUNT(*) FILTER (WHERE created_at IS NULL) AS missing_timestamps,
    COUNT(*) FILTER (WHERE note IS NULL OR TRIM(note) = '')
        AS blank_notes
FROM inventory_log;

-- Historical movements whose products cannot be found.
SELECT
    COUNT(*) AS orphan_inventory_logs,
    COUNT(DISTINCT il.product_id) AS distinct_missing_product_ids
FROM inventory_log il
LEFT JOIN products p
    ON p.product_id = il.product_id
WHERE il.product_id IS NOT NULL
  AND p.product_id IS NULL;

-- Orphan inventory records grouped by reason.
SELECT
    il.reason,
    COUNT(*) AS log_count,
    COUNT(DISTINCT il.product_id) AS distinct_product_ids
FROM inventory_log il
LEFT JOIN products p
    ON p.product_id = il.product_id
WHERE il.product_id IS NOT NULL
  AND p.product_id IS NULL
GROUP BY il.reason
ORDER BY log_count DESC, il.reason;

-- Inventory history by movement reason.
SELECT
    reason,
    COUNT(*) AS movement_count,
    SUM(change_qty) AS net_quantity_change
FROM inventory_log
GROUP BY reason
ORDER BY movement_count DESC, reason;

-- Inspect a sample of correction notes.
SELECT
    log_id,
    product_id,
    change_qty,
    created_at,
    note
FROM inventory_log
WHERE LOWER(TRIM(reason)) IN ('correction', 'adjustment')
  AND note IS NOT NULL
  AND TRIM(note) <> ''
ORDER BY created_at DESC NULLS LAST
LIMIT 25;

-- ------------------------------------------------------------
-- 6. RECONCILE NEGATIVE STOCK AGAINST MOVEMENT HISTORY
-- ------------------------------------------------------------

SELECT
    p.product_id,
    p.product_name,
    p.stock_quantity AS current_stock,
    COALESCE(SUM(il.change_qty), 0) AS recorded_net_movement,
    COUNT(il.log_id) AS movement_count,
    p.stock_quantity - COALESCE(SUM(il.change_qty), 0)
        AS unexplained_difference
FROM products p
LEFT JOIN inventory_log il
    ON il.product_id = p.product_id
WHERE p.stock_quantity < 0
GROUP BY
    p.product_id,
    p.product_name,
    p.stock_quantity
ORDER BY p.stock_quantity, p.product_id;

-- ------------------------------------------------------------
-- 7. CUSTOMER DATA PROFILE
-- ------------------------------------------------------------

SELECT
    COUNT(*) AS total_customers,
    COUNT(*) FILTER (
        WHERE full_name IS NULL OR TRIM(full_name) = ''
    ) AS missing_names,
    COUNT(*) FILTER (
        WHERE email IS NULL OR TRIM(email) = ''
    ) AS missing_emails,
    COUNT(*) FILTER (
        WHERE phone IS NULL OR TRIM(phone) = ''
    ) AS missing_phone_numbers,
    COUNT(*) FILTER (
        WHERE city IS NULL OR TRIM(city) = ''
    ) AS missing_cities
FROM customers;

-- Duplicate nonblank email values.
-- Duplicate emails are a review item, not automatic proof
-- that two customer records represent the same person.
SELECT
    LOWER(TRIM(email)) AS normalised_email,
    COUNT(*) AS customer_records
FROM customers
WHERE email IS NOT NULL
  AND TRIM(email) <> ''
GROUP BY LOWER(TRIM(email))
HAVING COUNT(*) > 1
ORDER BY customer_records DESC, normalised_email
LIMIT 50;

-- ------------------------------------------------------------
-- 8. DATE COVERAGE
-- ------------------------------------------------------------

SELECT
    'orders' AS source_table,
    MIN(order_date) AS earliest_timestamp,
    MAX(order_date) AS latest_timestamp,
    COUNT(*) FILTER (WHERE order_date IS NULL) AS missing_timestamps
FROM orders

UNION ALL

SELECT
    'inventory_log',
    MIN(created_at),
    MAX(created_at),
    COUNT(*) FILTER (WHERE created_at IS NULL)
FROM inventory_log;

-- ------------------------------------------------------------
-- STAGE 2 COMPLETE
--
-- All results are diagnostic evidence.
-- No source records have been changed or deleted.
-- ------------------------------------------------------------

-- ============================================================
-- EVIDENCE 02: BUSINESS RECONCILIATION
-- Project: Kloud Kart Inventory and Order Management
-- Purpose:
--   Reconcile order totals, missing order-item prices, and
--   customer spending that cannot be attributed to a customer.
--
-- All queries are read-only.
-- Run against the populated kloudkart database.
-- ============================================================


-- ------------------------------------------------------------
-- 1. ORDER TOTALS VS. ITEM LINE TOTALS
-- ------------------------------------------------------------
-- Compare each order's recorded total with the sum of its
-- priced order-item lines.
--
-- Orders containing missing unit prices are excluded from the
-- fully-priced mismatch calculation. They are reported below.
-- The absolute difference is a reconciliation measure, not
-- proof of financial loss.

WITH order_line_totals AS (
    SELECT
        order_id,
        COUNT(*) FILTER (
            WHERE unit_price IS NULL
        ) AS missing_price_lines,
        SUM(quantity * unit_price) FILTER (
            WHERE unit_price IS NOT NULL
        ) AS priced_line_total
    FROM public.order_items
    GROUP BY order_id
),
reconciliation AS (
    SELECT
        o.order_id,
        o.total_amount,
        olt.missing_price_lines,
        olt.priced_line_total,
        ABS(o.total_amount - olt.priced_line_total) AS absolute_difference
    FROM public.orders AS o
    JOIN order_line_totals AS olt
        ON olt.order_id = o.order_id
)
SELECT
    COUNT(*) FILTER (
        WHERE missing_price_lines = 0
          AND ABS(total_amount - priced_line_total) > 0.01
    ) AS fully_priced_orders_with_mismatch,
    ROUND(
        SUM(absolute_difference) FILTER (
            WHERE missing_price_lines = 0
              AND ABS(total_amount - priced_line_total) > 0.01
        ),
        2
    ) AS sum_of_absolute_differences,
    COUNT(*) FILTER (
        WHERE missing_price_lines > 0
    ) AS orders_with_missing_price_lines,
    SUM(missing_price_lines) AS missing_unit_price_lines
FROM reconciliation;


-- ------------------------------------------------------------
-- 2. ORDERS WITH MISSING UNIT PRICES
-- ------------------------------------------------------------
-- Count missing price lines and the affected orders separately.
-- A missing price is not treated as a zero-priced item.

SELECT
    COUNT(*) AS missing_unit_price_lines,
    COUNT(DISTINCT order_id) AS affected_orders
FROM public.order_items
WHERE unit_price IS NULL;


-- ------------------------------------------------------------
-- 3. QUALIFYING SPENDING ORDERS WITH NO CUSTOMER MATCH
-- ------------------------------------------------------------
-- The spending report recognises complete, completed and
-- shipped orders. These are the qualifying orders whose
-- customer IDs do not match a row in the customers table.

SELECT
    COUNT(*) AS unmatched_qualifying_orders,
    COUNT(DISTINCT o.customer_id) AS distinct_missing_customer_ids,
    ROUND(SUM(o.total_amount), 2) AS unattributed_order_value
FROM public.orders AS o
LEFT JOIN public.customers AS c
    ON c.customer_id = o.customer_id
WHERE LOWER(BTRIM(o.status)) IN ('complete', 'completed', 'shipped')
  AND c.customer_id IS NULL;


-- ------------------------------------------------------------
-- 4. UNATTRIBUTED ORDERS VIEW RECONCILIATION
-- ------------------------------------------------------------
-- Verify that the dedicated view captures the qualifying
-- orders that cannot be assigned to a known customer.

SELECT
    COUNT(*) AS view_order_count,
    COUNT(DISTINCT customer_id) AS distinct_missing_customer_ids,
    ROUND(SUM(total_amount), 2) AS view_unattributed_value
FROM public.monday_report_unattributed_orders;


-- ------------------------------------------------------------
-- ------------------------------------------------------------
-- 5. CUSTOMER REPORT VS. QUALIFYING SOURCE ORDER TOTAL
-- ------------------------------------------------------------
-- The difference should reconcile to the value of qualifying
-- orders with unmatched customer references.

WITH source_total AS (
    SELECT
        SUM(total_amount) AS qualifying_source_total
    FROM public.orders
    WHERE LOWER(BTRIM(status)) IN ('complete', 'completed', 'shipped')
),
report_total AS (
    SELECT
        SUM(total_spent) AS attributed_report_total
    FROM public.monday_customer_spending_report
),
unattributed_total AS (
    SELECT
        SUM(total_amount) AS unattributed_total
    FROM public.monday_report_unattributed_orders
)
SELECT
    ROUND(source_total.qualifying_source_total, 2)
        AS qualifying_source_total,
    ROUND(report_total.attributed_report_total, 2)
        AS attributed_report_total,
    ROUND(unattributed_total.unattributed_total, 2)
        AS unattributed_order_total,
    ROUND(
        source_total.qualifying_source_total
        - report_total.attributed_report_total,
        2
    ) AS source_to_report_difference,
    ROUND(
        source_total.qualifying_source_total
        - report_total.attributed_report_total
        - unattributed_total.unattributed_total,
        2
    ) AS unreconciled_difference
FROM source_total
CROSS JOIN report_total
CROSS JOIN unattributed_total;

-- ============================================================
-- END OF EVIDENCE 02
-- ============================================================

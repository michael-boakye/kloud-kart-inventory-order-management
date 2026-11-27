-- ============================================================
-- EVIDENCE 03: SOLUTION VALIDATION
-- Project: Kloud Kart Inventory and Order Management
-- Purpose:
--   Verify that the implemented SQL solution objects exist
--   and that their key outputs satisfy the project requirements.
--
-- All queries are read-only.
-- No orders or stock movements are created by this file.
-- ============================================================


-- ------------------------------------------------------------
-- 1. ORDER PLACEMENT FUNCTION
-- ------------------------------------------------------------
-- Confirms that the atomic order-placement function exists.

SELECT
    p.proname AS function_name,
    pg_get_function_identity_arguments(p.oid) AS function_arguments,
    pg_get_function_result(p.oid) AS return_type
FROM pg_proc AS p
JOIN pg_namespace AS n
    ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname = 'place_order';


-- ------------------------------------------------------------
-- 2. STOCK AUDIT TRIGGER
-- ------------------------------------------------------------
-- Confirms that the stock-change audit trigger is installed
-- and enabled on the products table.

SELECT
    t.tgname AS trigger_name,
    c.relname AS table_name,
    CASE t.tgenabled
        WHEN 'O' THEN 'enabled'
        WHEN 'D' THEN 'disabled'
        WHEN 'R' THEN 'replica'
        WHEN 'A' THEN 'always'
        ELSE 'unknown'
    END AS trigger_status,
    pg_get_triggerdef(t.oid) AS trigger_definition
FROM pg_trigger AS t
JOIN pg_class AS c
    ON c.oid = t.tgrelid
JOIN pg_namespace AS n
    ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname = 'products'
  AND NOT t.tgisinternal
ORDER BY t.tgname;


-- ------------------------------------------------------------
-- 3. CATEGORY ROLLUP COMPLETENESS
-- ------------------------------------------------------------
-- Checks the number of category rows, unassigned-product row,
-- and total low-stock products represented by the rollup.
-- Low stock means stock_quantity <= 5.

SELECT
    COUNT(*) AS rollup_rows,
    COUNT(*) FILTER (
        WHERE category_id IS NOT NULL
    ) AS category_rows,
    COUNT(*) FILTER (
        WHERE category_id IS NULL
    ) AS unassigned_rows,
    SUM(low_stock_product_count) FILTER (WHERE reporting_parent_id IS NULL OR category_id IS NULL) AS summed_low_stock_count,
    SUM(negative_stock_count) FILTER (WHERE reporting_parent_id IS NULL OR category_id IS NULL) AS summed_negative_stock_count,
    SUM(zero_stock_count) FILTER (WHERE reporting_parent_id IS NULL OR category_id IS NULL) AS summed_zero_stock_count
FROM public.category_low_stock_rollup;


-- ------------------------------------------------------------
-- 4. CATEGORY ROLLUP ROOT AND UNASSIGNED TOTALS
-- ------------------------------------------------------------
-- Root categories and the unassigned row are the non-overlapping
-- reporting groups. Their totals should reconcile to the product
-- population with stock quantity <= 5.

SELECT
    category_name,
    low_stock_product_count,
    negative_stock_count,
    zero_stock_count
FROM public.category_low_stock_rollup
WHERE reporting_parent_id IS NULL
   OR category_id IS NULL
ORDER BY category_id NULLS LAST;


-- ------------------------------------------------------------
-- 5. CUSTOMER SPENDING REPORT COMPLETENESS
-- ------------------------------------------------------------
-- Confirms one row per customer, complete ranking, and top-100
-- membership. Customers without qualifying orders remain present.

SELECT
    COUNT(*) AS report_customer_rows,
    COUNT(DISTINCT customer_id) AS distinct_customers,
    COUNT(*) FILTER (
        WHERE total_spent = 0
    ) AS customers_without_qualifying_spend,
    MIN(customer_rank) AS first_rank,
    MAX(customer_rank) AS last_rank,
    COUNT(*) FILTER (
        WHERE is_top_100
    ) AS top_100_rows,
    COUNT(*) FILTER (
        WHERE is_top_100 AND customer_rank <= 100
    ) AS correctly_flagged_top_100_rows
FROM public.monday_customer_spending_report;


-- ------------------------------------------------------------
-- ------------------------------------------------------------
-- ------------------------------------------------------------
-- 6. MONTHLY AND RUNNING SPENDING STRUCTURE
-- ------------------------------------------------------------
-- Both fields are JSON objects keyed by YYYY-MM month labels.
-- Each customer should have 12 monthly and 12 running values.

SELECT
    COUNT(*) AS report_rows,
    COUNT(*) FILTER (
        WHERE jsonb_typeof(monthly_spending) = 'object'
          AND (
              SELECT COUNT(*)
              FROM jsonb_object_keys(monthly_spending)
          ) = 12
    ) AS rows_with_12_months,
    COUNT(*) FILTER (
        WHERE jsonb_typeof(running_spending) = 'object'
          AND (
              SELECT COUNT(*)
              FROM jsonb_object_keys(running_spending)
          ) = 12
    ) AS rows_with_12_running_values
FROM public.monday_customer_spending_report;

-- 7. INVENTORY AUDIT TRAIL STRUCTURE
-- ------------------------------------------------------------
-- Confirms the additional audit fields exist on inventory_log.

SELECT
    column_name,
    data_type
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name = 'inventory_log'
  AND column_name IN (
      'stock_before',
      'stock_after',
      'performed_by',
      'order_id',
      'transaction_id'
  )
ORDER BY ordinal_position;


-- ------------------------------------------------------------
-- 8. INVENTORY AUDIT TRIGGER FUNCTION
-- ------------------------------------------------------------
-- Confirms that the trigger calls the intended audit function.

SELECT
    p.proname AS trigger_function,
    pg_get_function_result(p.oid) AS return_type
FROM pg_proc AS p
JOIN pg_namespace AS n
    ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname = 'log_product_stock_change';


-- ============================================================
-- END OF EVIDENCE 03
-- ============================================================

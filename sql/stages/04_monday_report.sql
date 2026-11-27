-- ============================================================
-- STAGE 4: MONDAY CUSTOMER SPENDING REPORT
-- ============================================================
--
-- BUSINESS RULES:
--   1. Count complete, completed and shipped orders as spending.
--   2. Exclude pending, cancelled and refunded orders.
--   3. Use orders.total_amount as the recorded order value.
--   4. Include every customer, including customers with no
--      qualifying orders.
--   5. Anchor the 12-month period to the latest order month
--      in the dataset, not the current system date.
--
-- OUTPUT:
--   One row per customer, including:
--   - Lifetime qualifying spend.
--   - Qualifying order count.
--   - Monthly spending for 12 calendar months.
--   - Running cumulative spending across those months.
--   - Rank and top-100 indicator.
--
-- ============================================================

CREATE OR REPLACE VIEW public.monday_customer_spending_report AS

WITH report_anchor AS (
    SELECT
        DATE_TRUNC('month', MAX(order_date))::DATE AS latest_month
    FROM orders
),

report_months AS (
    SELECT
        GENERATE_SERIES(
            latest_month - INTERVAL '11 months',
            latest_month,
            INTERVAL '1 month'
        )::DATE AS month_start
    FROM report_anchor
),

eligible_orders AS (
    SELECT
        order_id,
        customer_id,
        order_date,
        total_amount
    FROM orders
    WHERE LOWER(TRIM(status)) IN ('complete', 'completed', 'shipped')
),

customer_totals AS (
    SELECT
        c.customer_id,
        COALESCE(SUM(e.total_amount), 0)::NUMERIC(14,2)
            AS total_spent,
        COUNT(e.order_id) AS order_count
    FROM customers c
    LEFT JOIN eligible_orders e
        ON e.customer_id = c.customer_id
    GROUP BY c.customer_id
),

monthly_totals AS (
    SELECT
        customer_id,
        DATE_TRUNC('month', order_date)::DATE AS month_start,
        SUM(total_amount)::NUMERIC(14,2) AS monthly_spend
    FROM eligible_orders
    WHERE order_date IS NOT NULL
    GROUP BY
        customer_id,
        DATE_TRUNC('month', order_date)::DATE
),

customer_month_grid AS (
    SELECT
        c.customer_id,
        m.month_start,
        COALESCE(mt.monthly_spend, 0)::NUMERIC(14,2)
            AS monthly_spend
    FROM customers c
    CROSS JOIN report_months m
    LEFT JOIN monthly_totals mt
        ON mt.customer_id = c.customer_id
       AND mt.month_start = m.month_start
),

running_monthly AS (
    SELECT
        customer_id,
        month_start,
        monthly_spend,
        SUM(monthly_spend) OVER (
            PARTITION BY customer_id
            ORDER BY month_start
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        )::NUMERIC(14,2) AS running_spend
    FROM customer_month_grid
),

monthly_report AS (
    SELECT
        customer_id,

        JSONB_OBJECT_AGG(
            TO_CHAR(month_start, 'YYYY-MM'),
            monthly_spend
            ORDER BY month_start
        ) AS monthly_spending,

        JSONB_OBJECT_AGG(
            TO_CHAR(month_start, 'YYYY-MM'),
            running_spend
            ORDER BY month_start
        ) AS running_spending

    FROM running_monthly
    GROUP BY customer_id
),

ranked_customers AS (
    SELECT
        customer_id,
        ROW_NUMBER() OVER (
            ORDER BY
                total_spent DESC,
                order_count DESC,
                customer_id
        ) AS customer_rank
    FROM customer_totals
)

SELECT
    c.customer_id,
    c.full_name,
    c.email,

    ct.total_spent,
    ct.order_count,

    mr.monthly_spending,
    mr.running_spending,

    rc.customer_rank,

    (rc.customer_rank <= 100) AS is_top_100

FROM customers c

JOIN customer_totals ct
    ON ct.customer_id = c.customer_id

JOIN monthly_report mr
    ON mr.customer_id = c.customer_id

JOIN ranked_customers rc
    ON rc.customer_id = c.customer_id;

    -- ============================================================
-- DATA QUALITY: UNATTRIBUTED QUALIFYING ORDERS
-- ============================================================
-- Preserves qualifying orders whose customer references
-- cannot be matched to the customers table.
-- These records are excluded from customer-level reporting.
-- ============================================================

CREATE OR REPLACE VIEW public.monday_report_unattributed_orders AS
SELECT
    o.order_id,
    o.customer_id,
    o.order_date,
    o.status,
    o.total_amount
FROM orders o
LEFT JOIN customers c
    ON c.customer_id = o.customer_id
WHERE LOWER(TRIM(o.status))
      IN ('complete', 'completed', 'shipped')
  AND c.customer_id IS NULL;
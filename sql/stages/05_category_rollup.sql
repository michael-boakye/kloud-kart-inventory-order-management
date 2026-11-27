
-- ============================================================
-- STAGE 5: CATEGORY LOW-STOCK ROLLUP
-- ============================================================
--
-- BUSINESS RULES:
--   1. Low stock means stock_quantity <= 5.
--   2. Negative stock is separately identified.
--   3. Zero stock is included.
--   4. Categories with missing parents become reporting roots.
--   5. Cycles are broken logically at the lowest category ID.
--   6. Original category and product records are not modified.
--   7. Products without category assignments are reported
--      separately. This includes unresolved category IDs.
--
-- IMPORTANT:
--   The threshold of 5 is a proposed reporting assumption,
--   not an established Kloud Kart business policy.
--
-- ============================================================

CREATE OR REPLACE VIEW public.category_low_stock_rollup AS

WITH RECURSIVE

-- Follow each category's parent chain and detect cycles.
parent_walk AS (
    SELECT
        category_id AS start_id,
        category_id,
        parent_id,
        ARRAY[category_id] AS path,
        FALSE AS cycle_detected
    FROM categories

    UNION ALL

    SELECT
        w.start_id,
        p.category_id,
        p.parent_id,
        w.path || p.category_id,
        p.category_id = ANY(w.path)
    FROM parent_walk w
    JOIN categories p
        ON p.category_id = w.parent_id
    WHERE NOT w.cycle_detected
),

-- Find the lowest ID in each detected cycle.
cycle_breaks AS (
    SELECT DISTINCT
        (
            SELECT MIN(members.cycle_member)
            FROM UNNEST(
                w.path[
                    ARRAY_POSITION(w.path, w.category_id)
                    :
                    CARDINALITY(w.path) - 1
                ]
            ) AS members(cycle_member)
        ) AS root_category_id
    FROM parent_walk w
    WHERE w.cycle_detected
),

-- Build a safe reporting-only parent relationship.
reporting_categories AS (
    SELECT
        c.category_id,
        c.category_name,

        CASE
            WHEN c.category_id IN (
                SELECT root_category_id
                FROM cycle_breaks
            )
                THEN NULL

            WHEN c.parent_id IS NOT NULL
             AND NOT EXISTS (
                 SELECT 1
                 FROM categories p
                 WHERE p.category_id = c.parent_id
             )
                THEN NULL

            ELSE c.parent_id
        END AS reporting_parent_id

    FROM categories c
),

-- Traverse the reporting hierarchy from every category.
category_tree AS (
    SELECT
        category_id AS ancestor_id,
        category_id AS descendant_id,
        ARRAY[category_id] AS path
    FROM reporting_categories

    UNION ALL

    SELECT
        t.ancestor_id,
        c.category_id,
        t.path || c.category_id
    FROM category_tree t
    JOIN reporting_categories c
        ON c.reporting_parent_id = t.descendant_id
    WHERE NOT c.category_id = ANY(t.path)
),

-- Identify low-stock products.
low_stock_products AS (
    SELECT
        product_id,
        product_name,
        category_id,
        stock_quantity
    FROM products
    WHERE stock_quantity <= 5
),

-- Aggregate descendant products for each category.
category_rollup AS (
    SELECT
        t.ancestor_id AS category_id,
        c.category_name,
        c.reporting_parent_id,

        COUNT(l.product_id) AS low_stock_product_count,

        COUNT(l.product_id) FILTER (
            WHERE l.stock_quantity < 0
        ) AS negative_stock_count,

        COUNT(l.product_id) FILTER (
            WHERE l.stock_quantity = 0
        ) AS zero_stock_count,

        COALESCE(
            JSONB_AGG(
                JSONB_BUILD_OBJECT(
                    'product_id', l.product_id,
                    'product_name', l.product_name,
                    'stock_quantity', l.stock_quantity
                )
                ORDER BY l.stock_quantity, l.product_name, l.product_id
            ) FILTER (
                WHERE l.product_id IS NOT NULL
            ),
            '[]'::JSONB
        ) AS low_stock_products

    FROM category_tree t

    JOIN reporting_categories c
        ON c.category_id = t.ancestor_id

    LEFT JOIN low_stock_products l
        ON l.category_id = t.descendant_id

    GROUP BY
        t.ancestor_id,
        c.category_name,
        c.reporting_parent_id
),

-- Preserve products without a category assignment.
unassigned_products AS (
    SELECT
        NULL::INTEGER AS category_id,
        'Unassigned products'::TEXT AS category_name,
        NULL::INTEGER AS reporting_parent_id,

        COUNT(*) AS low_stock_product_count,

        COUNT(*) FILTER (
            WHERE stock_quantity < 0
        ) AS negative_stock_count,

        COUNT(*) FILTER (
            WHERE stock_quantity = 0
        ) AS zero_stock_count,

        COALESCE(
            JSONB_AGG(
                JSONB_BUILD_OBJECT(
                    'product_id', product_id,
                    'product_name', product_name,
                    'stock_quantity', stock_quantity
                )
                ORDER BY stock_quantity, product_name, product_id
            ),
            '[]'::JSONB
        ) AS low_stock_products

    FROM low_stock_products
    WHERE category_id IS NULL
       OR NOT EXISTS (
           SELECT 1
           FROM categories c
           WHERE c.category_id = low_stock_products.category_id
       )
)

-- Final report.
SELECT *
FROM (
    SELECT * FROM category_rollup

    UNION ALL

    SELECT * FROM unassigned_products
) AS report
ORDER BY category_id NULLS LAST, category_name;

-- ============================================================
-- STAGE 1: LOAD AND INSPECT
-- Kloud Kart Inventory and Order Management
-- ============================================================
--
-- PURPOSE:
-- Verify the supplied dataset has been loaded correctly and
-- inspect the original database structure.
--
-- IMPORTANT:
-- This stage is READ-ONLY.
-- It does not execute schema.sql or load.sql.
-- schema.sql drops and recreates the source tables.
--
-- EXPECTED SOURCE ROW COUNTS:
-- categories:     94
-- products:       4,023
-- customers:      40,420
-- orders:         159,384
-- order_items:    336,559
-- inventory_log:  282,352
--
-- ============================================================

\set ON_ERROR_STOP on
\timing on

-- ------------------------------------------------------------
-- 1. Verify that all expected source tables exist.
-- ------------------------------------------------------------

DO $$
DECLARE
    v_table TEXT;
    v_tables TEXT[] := ARRAY[
        'categories',
        'products',
        'customers',
        'orders',
        'order_items',
        'inventory_log'
    ];
BEGIN
    FOREACH v_table IN ARRAY v_tables
    LOOP
        IF to_regclass('public.' || v_table) IS NULL THEN
            RAISE EXCEPTION
                'Required source table public.% does not exist',
                v_table;
        END IF;
    END LOOP;

    RAISE NOTICE 'All six source tables exist.';
END;
$$;

-- ------------------------------------------------------------
-- 2. Verify loaded row counts against the supplied extracts.
-- ------------------------------------------------------------

DO $$
DECLARE
    v_actual BIGINT;
BEGIN
    SELECT COUNT(*) INTO v_actual FROM categories;
    IF v_actual <> 94 THEN
        RAISE EXCEPTION
            'categories: expected 94 rows, found %', v_actual;
    END IF;

    SELECT COUNT(*) INTO v_actual FROM products;
    IF v_actual <> 4023 THEN
        RAISE EXCEPTION
            'products: expected 4023 rows, found %', v_actual;
    END IF;

    SELECT COUNT(*) INTO v_actual FROM customers;
    IF v_actual <> 40420 THEN
        RAISE EXCEPTION
            'customers: expected 40420 rows, found %', v_actual;
    END IF;

    SELECT COUNT(*) INTO v_actual FROM orders;
    IF v_actual <> 159384 THEN
        RAISE EXCEPTION
            'orders: expected 159384 rows, found %', v_actual;
    END IF;

    SELECT COUNT(*) INTO v_actual FROM order_items;
    IF v_actual <> 336559 THEN
        RAISE EXCEPTION
            'order_items: expected 336559 rows, found %', v_actual;
    END IF;

    SELECT COUNT(*) INTO v_actual FROM inventory_log;
    IF v_actual <> 282352 THEN
        RAISE EXCEPTION
            'inventory_log: expected 282352 rows, found %', v_actual;
    END IF;

    RAISE NOTICE 'All six source row counts match the expected dataset.';
END;
$$;

-- ------------------------------------------------------------
-- 3. Produce a readable source-table row-count report.
-- ------------------------------------------------------------

SELECT 'categories' AS table_name, COUNT(*) AS row_count
FROM categories

UNION ALL

SELECT 'products', COUNT(*) FROM products

UNION ALL

SELECT 'customers', COUNT(*) FROM customers

UNION ALL

SELECT 'orders', COUNT(*) FROM orders

UNION ALL

SELECT 'order_items', COUNT(*) FROM order_items

UNION ALL

SELECT 'inventory_log', COUNT(*) FROM inventory_log

ORDER BY table_name;

-- ------------------------------------------------------------
-- 4. Inspect columns and data types.
-- ------------------------------------------------------------

SELECT
    table_name,
    ordinal_position,
    column_name,
    data_type,
    character_maximum_length,
    numeric_precision,
    numeric_scale,
    is_nullable,
    column_default
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name IN (
      'categories',
      'products',
      'customers',
      'orders',
      'order_items',
      'inventory_log'
  )
ORDER BY table_name, ordinal_position;

-- ------------------------------------------------------------
-- 5. Inspect declared primary, foreign and check constraints.
-- ------------------------------------------------------------

SELECT
    t.relname AS table_name,
    c.conname AS constraint_name,
    CASE c.contype
        WHEN 'p' THEN 'PRIMARY KEY'
        WHEN 'f' THEN 'FOREIGN KEY'
        WHEN 'c' THEN 'CHECK'
        WHEN 'u' THEN 'UNIQUE'
        ELSE c.contype::TEXT
    END AS constraint_type,
    pg_get_constraintdef(c.oid) AS definition
FROM pg_constraint c
JOIN pg_class t
    ON t.oid = c.conrelid
JOIN pg_namespace n
    ON n.oid = t.relnamespace
WHERE n.nspname = 'public'
  AND t.relname IN (
      'categories',
      'products',
      'customers',
      'orders',
      'order_items',
      'inventory_log'
  )
ORDER BY t.relname, c.contype, c.conname;

-- ------------------------------------------------------------
-- 6. Inspect indexes.
-- ------------------------------------------------------------

SELECT
    tablename,
    indexname,
    indexdef
FROM pg_indexes
WHERE schemaname = 'public'
  AND tablename IN (
      'categories',
      'products',
      'customers',
      'orders',
      'order_items',
      'inventory_log'
  )
ORDER BY tablename, indexname;

-- ------------------------------------------------------------
-- 7. Inspect approximate table sizes.
-- ------------------------------------------------------------

SELECT
    relname AS table_name,
    pg_size_pretty(pg_total_relation_size(oid)) AS total_size,
    pg_size_pretty(pg_relation_size(oid)) AS table_size,
    pg_size_pretty(
        pg_total_relation_size(oid)
        - pg_relation_size(oid)
    ) AS indexes_and_toast_size
FROM pg_class
WHERE relnamespace = 'public'::regnamespace
  AND relkind IN ('r', 'p')
  AND relname IN (
      'categories',
      'products',
      'customers',
      'orders',
      'order_items',
      'inventory_log'
  )
ORDER BY pg_total_relation_size(oid) DESC;

-- ------------------------------------------------------------
-- STAGE 1 COMPLETE
-- No source records have been modified.
-- ------------------------------------------------------------

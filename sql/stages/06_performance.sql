-- ============================================================
-- STAGE 6: PERFORMANCE MEASUREMENT
-- ============================================================
--
-- PURPOSE
-- Reproduce performance measurements for:
--   1. Category low-stock rollup.
--   2. Full Monday customer-spending report.
--
-- IMPORTANT
-- EXPLAIN ANALYZE executes the SELECT statement.
-- These benchmark queries are read-only.
-- No permanent PostgreSQL configuration is changed.
--
-- ============================================================
-- HISTORICAL MEASUREMENTS
-- ============================================================
--
-- CATEGORY LOW-STOCK REPORT
--
-- Execution time: 26.968 ms
-- Rows returned: 95
-- Products scanned: 4,023
-- Low-stock products identified: 1,685
-- Shared buffer hits: 50
-- Temporary disk activity: None reported.
--
-- Decision:
-- The category report performs well below the
-- approximately two-second business target.
-- No additional index was justified by this measurement.
--
-- MONDAY CUSTOMER REPORT
--
-- An earlier partial report query returned approximately
-- 2,020.642 ms. This is NOT the full-report baseline.
--
-- Full-report baseline:
-- Execution time: 4,048.064 ms (approximately 4.05 seconds).
--
-- Experiment 1: JIT disabled
-- Execution time: 3,212.975 ms (approximately 3.21 seconds).
-- Improvement against full baseline: approximately 20.6%.
--
-- Experiment 2: JIT disabled; work_mem = 64MB
-- Execution time: 2,838.336 ms (approximately 2.84 seconds).
-- Improvement against full baseline: approximately 29.9%.
-- Final sort used in-memory quicksort (27,710 kB).
-- No temporary disk reads or writes were reported.
--
-- Experiment 3: Also disable merge joins
-- Execution time: 2,796.888 ms (approximately 2.80 seconds).
-- Improvement against full baseline: approximately 30.9%.
-- Improvement over Experiment 2: approximately 41 ms (1.5%).
--
-- DECISION
--
-- Retain PostgreSQL's normal join strategy.
-- For the reporting session, test:
--   jit = off
--   work_mem = 64MB
--
-- Do not set work_mem globally to 64MB. Its memory use can
-- multiply across concurrent operations and sessions.
--
-- All full-report experiments returned 40,420 customers.
-- The 12-month grid contains 485,040 customer-month rows.
--
-- Measurements are individual runs, not averages.
-- Execution time can vary with cache state and system load.
--
-- ============================================================
-- REPRODUCIBLE BENCHMARK
-- ============================================================
--
-- SECTION 1: SHOW CURRENT SESSION SETTINGS
--
SHOW jit;
SHOW work_mem;

-- ============================================================
-- SECTION 2: CATEGORY LOW-STOCK REPORT
-- ============================================================
--
-- Expected output:
--   95 rows.
--
-- Inspect execution time, shared buffers and temporary I/O.
--
EXPLAIN (ANALYZE, BUFFERS, SETTINGS)
SELECT *
FROM public.category_low_stock_rollup;

-- ============================================================
-- SECTION 3: FULL MONDAY REPORT - CURRENT SESSION SETTINGS
-- ============================================================
--
-- Expected output:
--   40,420 customer rows.
--
-- This measures the complete report, not just the top 100.
--
EXPLAIN (ANALYZE, BUFFERS, SETTINGS)
SELECT *
FROM public.monday_customer_spending_report;

-- ============================================================
-- SECTION 4: FULL MONDAY REPORT - SELECTED OPTIMISATION
-- ============================================================
--
-- Apply settings only inside this transaction.
-- PostgreSQL automatically restores the previous settings
-- when the transaction is rolled back.
--
BEGIN;

SET LOCAL jit = off;
SET LOCAL work_mem = '64MB';

SHOW jit;
SHOW work_mem;

EXPLAIN (ANALYZE, BUFFERS, SETTINGS)
SELECT *
FROM public.monday_customer_spending_report;

ROLLBACK;

-- ============================================================
-- END OF STAGE 6
-- ============================================================

-- ============================================================
-- LATEST VERIFIED BENCHMARK RUN: 26 NOVEMBER 2026
-- ============================================================
--
-- Environment:
--   PostgreSQL 18.7 in Docker.
--
-- CATEGORY LOW-STOCK REPORT
--   Execution time: 38.674 ms.
--   Rows returned: 95.
--   Low-stock products: 1,685.
--   Shared buffer hits: 52.
--   Temporary disk reads/writes: None reported.
--
-- FULL MONDAY CUSTOMER REPORT
--
-- Default session:
--   jit = on
--   work_mem = 4MB
--   Execution time: 5,767.862 ms.
--   Rows returned: 40,420.
--   Temporary blocks read: 1,806.
--   Temporary blocks written: 1,809.
--
-- Optimised reporting session:
--   jit = off
--   work_mem = 64MB
--   Execution time: 3,882.653 ms.
--   Rows returned: 40,420.
--   Temporary disk reads/writes: None reported.
--
-- Improvement in this paired run:
--   Approximately 32.7% lower execution time.
--
-- Interpretation:
--   Session-level JIT and work_mem settings improved the
--   measured full-report runtime in this run.
--   The report returned the expected number of customers.
--   The optimised plan avoided the temporary disk activity
--   observed under the default settings.
--
--   These are individual measurements, not averages.
--   They do not establish a guaranteed production runtime.
--   The 64MB work_mem setting must remain session-scoped.
--
-- ============================================================

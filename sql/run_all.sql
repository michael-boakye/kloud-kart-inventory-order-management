
-- ============================================================
-- KLOUD KART: INVENTORY AND ORDER MANAGEMENT
-- PROJECT EXECUTION FILE
-- ============================================================
--
-- PURPOSE:
--   Calls all eight project stages in the intended order.
--
-- IMPORTANT:
--   The stage files contain the SQL implementation and supporting
--   documentation for the eight project stages. This file executes
--   them in the intended order. It does not reload the source data.
--
-- ============================================================

\set ON_ERROR_STOP on

\echo 'STAGE 1: LOAD AND INSPECT'
\ir stages/01_load_and_look.sql

\echo 'STAGE 2: DATA QUALITY DIAGNOSIS'
\ir stages/02_diagnose.sql

\echo 'STAGE 3: ATOMIC STOCK RESERVATION'
\ir stages/03_stop_overselling.sql

\echo 'STAGE 4: MONDAY CUSTOMER SPENDING REPORT'
\ir stages/04_monday_report.sql

\echo 'STAGE 5: CATEGORY LOW-STOCK ROLLUP'
\ir stages/05_category_rollup.sql

\echo 'STAGE 6: PERFORMANCE MEASUREMENT'
\ir stages/06_performance.sql

\echo 'STAGE 7: INVENTORY AUDIT TRAIL'
\ir stages/07_audit_trail.sql

\echo 'STAGE 8: DOCUMENTATION AND WRITE-UP'
\ir stages/08_write_up.sql

\echo 'ALL EIGHT PROJECT STAGES COMPLETED.'

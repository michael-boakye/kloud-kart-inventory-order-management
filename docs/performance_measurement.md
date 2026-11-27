# Kloud Kart — Performance Measurement Report

## 1. Objective

This report evaluates the performance of two database outputs:

1. The Monday customer-spending report.
2. The category low-stock rollup.

The objective is to measure complete query execution, identify expensive operations, test controlled PostgreSQL session settings, and document decisions supported by execution-plan evidence.

## 2. Test environment and method

- Database: PostgreSQL 18.7.
- Runtime: PostgreSQL running in Docker Desktop.
- Customer records: 40,420.
- Orders: 159,384.
- Products: 4,023.
- Category records: 94.
- Measurement method: `EXPLAIN (ANALYZE, BUFFERS, SETTINGS)`.
- Workload: complete report views, not only the top-100 customer subset.

`EXPLAIN ANALYZE` executes the query and reports actual execution statistics. Buffer and temporary I/O information helps identify whether a query is relying on memory or spilling intermediate results to disk.

The benchmark SQL is maintained in `sql/stages/06_performance.sql`.

## 3. Monday customer-spending report

### Report workload

The report returns one row for every customer, including customers with no qualifying orders.

It also generates a 12-month monthly-spending series for every customer:

- Customers: 40,420.
- Customer-month rows: 485,040 (40,420 × 12).
- Qualifying orders: 124,199.

### Historical optimisation experiments

Earlier full-report experiments produced these results:

| Experiment | Execution time |
|---|---:|
| Historical baseline | 4,048.064 ms |
| JIT disabled | 3,212.975 ms |
| JIT disabled; work_mem 64 MB | 2,838.336 ms |
| Also disabled merge joins | 2,796.888 ms |

Disabling merge joins improved the preceding experiment by only approximately 41 ms (1.5%). This was not sufficient evidence to justify forcing a join strategy. PostgreSQL's normal join planning was retained.

These historical results are individual runs and should not be treated as guaranteed timings.

### Latest verified benchmark — 26 November 2026

| Configuration | Execution time | Temporary blocks read | Temporary blocks written |
|---|---:|---:|---:|
| Default: JIT on; work_mem 4 MB | 5,767.862 ms | 1,806 | 1,809 |
| Tuned: JIT off; work_mem 64 MB | 3,882.653 ms | 0 | 0 |

Both executions returned all 40,420 customer rows.

The tuned execution was approximately 32.7% faster than the default execution in this paired run. Its execution plan also reported no temporary disk reads or writes, unlike the default plan.

The default plan spent approximately 1,086.685 ms on JIT compilation. The tuned plan avoided that compilation overhead.

### Decision

Use the following settings when running the full report, subject to workload testing:

```sql
SET jit = off;
SET work_mem = '64MB';
```

These settings must be applied at session level, not globally.

The 64 MB setting can increase memory consumption when multiple operations or concurrent sessions use it. Applying it indiscriminately across the server could create memory pressure.

The benchmark uses `SET LOCAL` inside a transaction and rolls the transaction back so the settings do not persist beyond the test.

The latest result is below four seconds, but a production service-level guarantee cannot be inferred from one local benchmark run.

## 4. Category low-stock rollup

### Latest verified benchmark — 26 November 2026

| Measurement | Result |
|---|---:|
| Execution time | 38.674 ms |
| Rows returned | 95 |
| Products scanned | 4,023 |
| Low-stock products identified | 1,685 |
| Shared buffer hits | 52 |
| Temporary disk reads/writes | None reported |

The report includes category-level subtree totals and a separate unassigned-products row.

The category rollup completed in approximately 39 milliseconds, comfortably below the approximately two-second business target.

The execution plan shows a sequential scan of the products table. Given the measured runtime and the size of the current dataset, an additional index was not justified by this benchmark.

The earlier measurement was 26.968 ms with 50 shared buffer hits. The difference between the two runs is treated as normal measurement variation, not evidence of a regression.

## 5. Reproduction

From the project root, run:

```powershell
Get-Content .\sql\stages\06_performance.sql -Raw |
    docker exec -i kloudkart-postgres psql `
        -X `
        -v ON_ERROR_STOP=1 `
        -U kloudkart_user `
        -d kloudkart
```

The script measures:

1. The category low-stock rollup.
2. The complete customer report under the current session settings.
3. The complete customer report with JIT disabled and work_mem set to 64 MB.

The script uses read-only SELECT statements for measurement. Its tuned settings are transaction-local and are rolled back.

## 6. Measurement limitations

- The recorded timings are individual runs, not averages across repeated trials.
- Cache state, system load, Docker resource allocation, and concurrent activity can affect execution time.
- The latest default and tuned measurements were run sequentially, not as a statistically controlled benchmark.
- The historical 2,020.642 ms result was a partial top-100 query and is not comparable to the full report.
- The measurements describe this local PostgreSQL environment, not a production workload.
- The dataset includes future-dated orders; report behaviour is anchored to the latest order date in the dataset.
- No claim is made that the measured runtime will remain constant as the dataset or concurrent workload grows.

## 7. Final performance decision

Retain the current report and category-rollup implementations.

For the full Monday report, use session-level JIT and work_mem tuning as the tested configuration, while retaining PostgreSQL's normal join planning.

Do not add indexes or force join strategies without further evidence that they improve the actual workload.

The category rollup already meets its response-time target by a wide margin. The customer report is substantially improved under the tuned configuration, but should be monitored and benchmarked again as order volume grows.

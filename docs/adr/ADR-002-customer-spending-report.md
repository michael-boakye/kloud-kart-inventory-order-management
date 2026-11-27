# ADR-002 — Customer Spending Report and Unattributed Order Reporting

## 1. Status

**Accepted and implemented.**

The customer spending report and its supporting exception view have been implemented in PostgreSQL and validated against the supplied Kloud Kart dataset.

The implementation is documented in `sql/stages/04_monday_report.sql`. Validation and reconciliation results are recorded in `evidence/02_business_reconciliation.sql` and `evidence/03_solution_validation.sql`.

## 2. Context

Kloud Kart requires a reliable Monday customer-spending report. The report must provide:

- Every customer in the customer table, including customers with no qualifying orders.
- Each customer's total qualifying spend and order count.
- Monthly spending for the trailing 12-month reporting window.
- A running cumulative spending value across those 12 months.
- A ranking of customers, with the top 100 identified.

The report must also be practical to execute on the existing PostgreSQL environment, without introducing a separate data warehouse or additional infrastructure.

The supplied data presented several reporting challenges:

- Order statuses were not consistently formatted.
- Some orders referenced customer IDs that did not exist in the customer table.
- The dataset included customers with no qualifying spending.
- The reporting period needed to be derived from the available data rather than assuming that the computer's current date represented the latest reporting month.
- Monthly and cumulative values needed to remain complete even when a customer had no orders in a particular month.

A report that silently excludes unmatched orders or customers with zero spending would provide an incomplete picture of the source data.

## 3. Decision drivers

The design was evaluated against these requirements:

1. **Completeness:** retain every customer, including customers with zero qualifying orders.
2. **Consistent business rules:** apply one documented definition of qualifying spending.
3. **Correct time series:** provide exactly 12 reporting months for every customer.
4. **Accurate cumulative values:** calculate running monthly spending in chronological order.
5. **Deterministic ranking:** ensure that customers with equal spending receive a consistent order.
6. **Reconciliation:** account for qualifying orders that cannot be attributed to a known customer.
7. **Performance:** reduce report execution time without requiring new infrastructure.
8. **Maintainability:** keep the reporting logic in reusable database views rather than requiring repeated manual calculations.

## 4. Options considered

### Option A — Generate the report outside the database

Extract customer and order records into an external script or spreadsheet and calculate the report there.

**Rejected because:**

- It would introduce another processing step.
- Large extracts would have to be transferred and processed repeatedly.
- Reporting logic could become separated from the database's source data.
- It would add operational work without addressing the requirement to use the existing PostgreSQL environment.

### Option B — Exclude customers with no qualifying orders

Build the report from orders and join customers only where a qualifying order exists.

**Rejected because:**

- Customers with no qualifying spending would disappear.
- The report would no longer represent the complete customer population.
- The number of customers returned would depend on purchasing activity rather than the customer register.

### Option C — Count every order status as spending

Include pending, cancelled and refunded orders alongside completed orders.

**Rejected because:**

- These statuses do not represent completed customer spending under the adopted reporting rule.
- Including them would overstate or otherwise misrepresent qualifying spending.
- The report would not have a consistent business definition.

### Option D — Attribute unmatched orders to guessed customers

Attempt to associate unmatched customer IDs with existing customers using names, emails or other assumptions.

**Rejected because:**

- The available evidence does not establish the correct customer identity.
- Guessing would create false attribution.
- It would conceal a source-data integrity problem rather than expose it.

### Option E — Build a database view with a separate exception view

Use PostgreSQL views to produce the complete customer report and separately preserve qualifying orders that cannot be linked to a customer.

**Selected because:**

- It keeps the reporting logic close to the source data.
- It preserves customers with no qualifying orders.
- It applies consistent status and date rules.
- It makes unmatched orders visible without inventing customer identities.
- It supports repeatable validation and reconciliation.

## 5. Architectural decision

Implement two database views:

- `monday_customer_spending_report`
- `monday_report_unattributed_orders`

The first provides the customer-level report. The second captures qualifying orders whose customer IDs do not match a record in the customer table.

The views are implemented in `sql/stages/04_monday_report.sql`.

The reporting rules are:

- Qualifying statuses are `complete`, `completed` and `shipped`, after applying `LOWER(TRIM(status))`.
- Pending, cancelled, canceled and refunded orders are excluded from qualifying spending.
- The reporting window contains the latest 12 months available in the supplied orders dataset.
- The 12-month window is anchored to the latest month in the dataset.
- Lifetime qualifying spending and lifetime qualifying order count are used for customer ranking.
- Customers with no qualifying orders remain in the report with zero totals.
- Unmatched qualifying orders are reported separately and are not assigned to another customer.

## 6. Implementation details

### 6.1 Determine the reporting window

The `report_anchor` CTE obtains the latest order date from the orders table and truncates it to the beginning of its month.

The `report_months` CTE generates 12 consecutive months, beginning 11 months before the latest month and ending in the latest month.

This avoids hardcoding a reporting period that would become outdated as new data arrives.

**Important limitation:** this is a data-anchored reporting window, not automatically the 12 months preceding the actual execution date. If the dataset is refreshed, the window moves with its latest order date.

### 6.2 Identify qualifying orders

The `eligible_orders` CTE normalizes order status using `LOWER(TRIM(status))`.

Only `complete`, `completed` and `shipped` are included.

This ensures that differences in capitalization or surrounding spaces do not create inconsistent status treatment.

The report uses the stored `orders.total_amount` for order-level spending. It does not silently reconstruct order totals from item prices.

### 6.3 Calculate customer totals

The `customer_totals` CTE starts with the customers table and uses a left join to qualifying orders.

This is important because an inner join would remove customers who have never placed a qualifying order.

`COALESCE` converts missing aggregate values into zero. The report therefore retains the full customer population and gives customers without qualifying orders zero spending and zero order count.

### 6.4 Build a complete customer-month grid

The `customer_month_grid` CTE combines the customer population with the 12 generated reporting months.

This produces 12 monthly records for every customer before the monthly values are aggregated into the final report.

The `monthly_totals` CTE calculates actual monthly spending. A left join then fills months without qualifying orders with zero.

For the supplied dataset:

- Customers: 40,420
- Reporting months per customer: 12
- Customer-month records: 485,040

This structure prevents months with no purchases from disappearing from the report.

### 6.5 Calculate running monthly spending

The `running_monthly` CTE uses a window function:

`SUM(monthly_spend) OVER (PARTITION BY customer_id ORDER BY month ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)`

This calculates each customer's cumulative spending from the first reporting month through the current month.

Partitioning by customer prevents one customer's spending from affecting another customer's running total.

Ordering by month ensures the cumulative values follow the correct chronological sequence.

### 6.6 Present monthly values as JSON objects

The `monthly_report` CTE uses `JSONB_OBJECT_AGG` to produce two month-keyed JSON objects:

- `monthly_spending`
- `running_spending`

The keys use the `YYYY-MM` format.

JSON objects provide a consistent way to return the 12 monthly values in a single customer-level record.

Validation confirmed that both fields are JSON objects and that all 40,420 customers have 12 monthly values and 12 running values.

### 6.7 Rank customers deterministically

The `ranked_customers` CTE uses `ROW_NUMBER()` to rank customers by:

1. Lifetime qualifying spending, descending.
2. Qualifying order count, descending.
3. Customer ID, ascending.

The customer ID provides a final deterministic tie-breaker.

The report exposes the rank and a Boolean top-100 indicator.

### 6.8 Preserve unattributed qualifying orders

The separate `monday_report_unattributed_orders` view uses a left join from qualifying orders to customers and retains orders where no matching customer exists.

This ensures that qualifying orders with missing customer references are not silently discarded from reconciliation.

The exception view does not guess customer identities or modify the original orders.

## 7. Consequences and trade-offs

### Benefits

- All 40,420 customers are represented.
- Customers without qualifying spending remain visible.
- Every customer receives a complete 12-month reporting series.
- Monthly and cumulative values are available in structured JSON objects.
- Ranking is deterministic.
- Unmatched qualifying orders remain visible for investigation.
- The two views can be queried repeatedly without manually rebuilding the report.

### Trade-offs and limitations

- The report calculates lifetime totals and rankings from all qualifying orders, while the monthly JSON fields cover only the trailing 12-month window. These are intentionally different scopes.
- The 12-month window follows the latest date in the supplied dataset. A production reporting process should confirm whether the business instead requires a calendar-based reporting cutoff.
- The report uses stored order totals. Differences between order totals and item-line calculations require separate investigation.
- Unmatched orders cannot be attributed until the underlying customer references are corrected.
- The views calculate their results when queried; they are not materialized snapshots.
- Performance can vary with data volume, cache state, server resources and concurrent workload.

## 8. Validation and evidence

The implementation was checked against the supplied dataset.

### Report completeness

- Customer rows returned: 40,420
- Distinct customers returned: 40,420
- Customers with no qualifying orders: 1,838
- Top-100 customers identified: 100
- Customer ranks: 1 to 40,420

### Monthly calculations

- Expected customer-month records: 485,040
- Customers with 12 monthly spending values: 40,420
- Customers with 12 running spending values: 40,420
- Monthly count mismatches: 0
- Running monthly count mismatches: 0
- Running total mismatches: 0

### Unattributed-order reconciliation

The exception view returned:

- Unmatched qualifying orders: 155
- Distinct missing customer IDs: 146
- Unattributed qualifying order value: 427,668.87

The source and report totals reconcile as follows:

| Reconciliation item | Amount |
|---|---:|
| Qualifying source order total | 380,566,270.90 |
| Customer-attributed report total | 380,138,602.03 |
| Unattributed qualifying order value | 427,668.87 |
| Unreconciled difference | 0.00 |

The difference between the source total and customer-attributed report total is fully explained by the qualifying orders with unmatched customer references.

These figures establish reconciliation for the adopted qualifying-order rule. They do not establish that every stored order total is independently correct.

### Performance measurements

The report was measured using `EXPLAIN ANALYZE` in the local PostgreSQL environment.

A paired measurement recorded:

- Default settings: approximately 5.77 seconds.
- Tuned session settings: approximately 3.88 seconds.
- Both executions returned 40,420 customer rows.
- The tuned execution was approximately 32.7% faster in that paired run.

The tuned test used session-level settings:

- `jit = off`
- `work_mem = '64MB'`

These settings were tested for the report rather than applied globally to the PostgreSQL server.

The measurements are local benchmark observations, not a guaranteed production service-level agreement.

**Evidence locations:**

- `sql/stages/04_monday_report.sql`
- `sql/stages/06_performance.sql`
- `evidence/02_business_reconciliation.sql`
- `evidence/03_solution_validation.sql`
- `docs/performance_measurement.md`

## 9. Future considerations

1. **Resolve unmatched customer references:** investigate the 146 missing customer IDs and establish a controlled correction process.
2. **Agree on the reporting cutoff:** confirm whether the business wants the latest 12 months in the dataset or the 12 calendar months preceding each Monday report.
3. **Formalize status definitions:** maintain an agreed business definition of which order statuses count as completed spending.
4. **Monitor report performance:** repeat benchmarks as the dataset grows and under representative concurrent workloads.
5. **Consider materialization only when justified:** if the report becomes too expensive to calculate on demand, evaluate a refreshable reporting structure while preserving data freshness and reconciliation.
6. **Add operational monitoring:** record report execution time, row counts and reconciliation differences during the actual Monday reporting process.

These are future considerations, not claims that additional infrastructure or monitoring has already been implemented.

## 10. Final decision

The PostgreSQL view-based approach is accepted because it produces a complete customer spending report, applies consistent qualifying-order rules, provides a full 12-month customer spending series, and makes unattributed qualifying orders visible.

The separate exception view is an essential part of the decision: it prevents missing customer references from being hidden inside an apparently complete report.

The implementation has passed the documented completeness, monthly calculation, ranking and reconciliation checks against the supplied dataset. Performance tuning has also demonstrated a measurable improvement in the local test environment without requiring new infrastructure.
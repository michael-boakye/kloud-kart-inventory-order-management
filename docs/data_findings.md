# Kloud Kart — Data Findings and Integrity Diagnosis

## 1. Executive summary

The initial database contained 822,832 rows across six tables. The investigation identified weaknesses in inventory accuracy, order integrity, customer attribution, category relationships and historical audit information.

The most significant operational risk was inventory reliability. Fourteen products had negative stock, and the original order-placement process did not provide sufficient protection against simultaneous purchases competing for the final available unit.

The investigation also identified incomplete customer attribution, missing order-item prices, order-total mismatches and defects in the category hierarchy.

The solution addresses the principal database-control weaknesses while preserving questionable historical records as visible exceptions rather than silently changing or inventing data.

## 2. Dataset inspected

| Table | Rows loaded |
|---|---:|
| categories | 94 |
| products | 4,023 |
| customers | 40,420 |
| orders | 159,384 |
| order_items | 336,559 |
| inventory_log | 282,352 |
| **Total** | **822,832** |

The original schema contained primary keys but no foreign-key constraints. The inspection also identified no supporting indexes beyond the primary-key indexes.

## 3. Findings ranked by business risk

### Critical — inventory reliability and overselling

The investigation identified:

- 14 products with negative stock quantities.
- 577 products with zero stock.
- 1,094 products with stock between one and five units.
- 1,685 products at or below the proposed low-stock threshold of five units.
- An unexplained four-unit discrepancy in the historical inventory reconciliation for product 6295.

The original order-placement process did not guarantee that competing transactions could not both attempt to purchase the same remaining stock.

**Business impact:** inaccurate product availability, overselling, cancelled orders, refunds and unreliable replenishment decisions.

**Implemented response:**

- Atomic conditional stock reservation through `place_order`.
- A controlled stock-adjustment function.
- A database trigger that records stock changes in the inventory audit log.
- Concurrency validation using the supplied, unchanged test suite.

All four supplied concurrency tests passed. The 400-buyer test sold exactly 50 available units, refused 350 attempts and recorded no errors.

The historical discrepancy for product 6295 remains an investigation item. The available records do not establish its cause.

### High — order and customer data integrity

The investigation identified three separate issues:

**Order-item references**
- 692 order-item rows referenced missing orders.
- 689 distinct missing order IDs were involved.
- No orphaned order-item product references were identified.

**Missing unit prices**
- 148 order-item rows had NULL unit prices.
- These affected 147 orders.

**Order-total reconciliation**
- 2,279 fully priced orders had header totals that differed from the sum of their item lines.
- The sum of the absolute differences was 3,760,997.98.
- Orders containing missing unit prices were excluded from this fully priced comparison.

The absolute difference is a reconciliation measure, not proof of financial loss.

A further 155 qualifying orders referenced missing customer IDs. These involved 146 distinct missing customer IDs and had a combined value of 427,668.87.

This explains the difference between the qualifying source-order total of 380,566,270.90 and the customer report total of 380,138,602.03.

**Business impact:** incomplete customer-spending reports, unreliable order reconciliation and reduced confidence in historical transaction records.

**Implemented response:**

- The customer report includes every known customer.
- Unmatched qualifying orders are retained in a separate unattributed-orders exception view.
- Missing customer identities and prices are not fabricated.
- Reconciliation differences remain visible for investigation.

### High — inconsistent order statuses

The source contains inconsistent status values, including `complete`, `completed`, `shipped`, `cancelled`, `canceled`, `pending` and `refunded`.

**Business impact:** inconsistent reporting when status values are interpreted without normalisation.

**Implemented response:**

The reporting logic normalises status values and counts only `complete`, `completed` and `shipped` orders as customer spending. Pending, cancelled and refunded orders are excluded.

### Medium — category hierarchy defects

The category inspection identified:

- 94 category records.
- Seven original root categories.
- Category 9003 (`Clearance`) referencing missing parent 8999.
- A cycle between categories 9001 and 9002.

**Business impact:** hierarchy traversal can loop, omit categories or produce misleading low-stock summaries.

**Implemented response:**

The recursive reporting logic:

- Breaks the cycle logically at category 9001.
- Treats the category with the missing parent as a separate reporting root.
- Includes unassigned products in a separate reporting row.
- Avoids modifying the original category records.

The resulting report contains 94 category rows and one unassigned-products row. Root and unassigned totals account for all 1,685 low-stock products.

Subcategory totals overlap with their parent totals and should not be added together.

### Medium — incomplete inventory audit history

The inventory log contained 282,352 records.

The investigation identified:

- 120 records referencing missing products.
- 281,927 records with blank notes.
- 425 records with nonblank notes.

**Business impact:** historical stock movements cannot always be independently explained or traced.

**Implemented response:**

A database trigger records new stock changes with structured before-and-after quantities, actor, reason, transaction reference and related order information where applicable.

Historical notes and missing references remain unchanged. The new controls improve future traceability but cannot reconstruct information that was never recorded.

## 4. Important reporting assumptions

1. Only `complete`, `completed` and `shipped` orders count as customer spending.
2. The 12-month reporting window is anchored to the latest month in the dataset rather than the computer's current date.
3. Lifetime customer ranking uses all qualifying order history.
4. Ranking ties are resolved by lifetime spend, order count and then customer ID.
5. Five units is a proposed low-stock threshold, not a confirmed company policy.
6. Missing customer and product references remain visible as exceptions.
7. Category hierarchy corrections are applied only to reporting traversal, not to the source records.
8. The sum of absolute order-total differences is not treated as confirmed financial loss.

## 5. Limitations and outstanding data-quality work

The implemented controls do not automatically repair historical data.

The following work remains necessary:

- Investigate negative stock balances and the unexplained four-unit discrepancy for product 6295.
- Investigate missing customer references and orphaned order-item records.
- Review order-header and item-line differences before making financial corrections.
- Determine valid prices for the 148 order-item rows with missing unit prices.
- Obtain Operations approval for the low-stock threshold.
- Improve the quality of notes and references supplied for future inventory movements.

Historical records should only be corrected through an authorised, documented process supported by source evidence.

## 6. Evidence and validation

The findings are supported by:

- `evidence/01_source_and_data_quality.sql` — source structure, row counts and data-quality checks.
- `evidence/02_business_reconciliation.sql` — order-item reconciliation and unattributed customer-order checks.
- `evidence/03_solution_validation.sql` — database objects, reporting completeness, category rollup and audit structure.
- `evidence/04_concurrency_and_audit_validation.md` — recorded results of the supplied concurrency tests.

The supplied `race_test.py` was not modified. All four tests passed in the previously recorded execution.

The performance measurements are documented separately in `docs/performance_measurement.md`.
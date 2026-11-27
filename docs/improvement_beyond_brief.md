# Improvement Beyond the Brief — Unattributed Order Exception Reporting

## 1. Background and problem

The Monday customer-spending report attributes qualifying order values to customer records. During data-quality analysis, the investigation identified qualifying orders whose `customer_id` values did not exist in the customers table.

If these orders were simply excluded, the report would show a lower total than the source qualifying-order population without explaining the difference. Assigning them to invented customers would introduce false information into the reporting system.

The project therefore needed a way to preserve visibility of these orders without compromising the accuracy of customer-level reporting.

## 2. Implemented improvement

A separate database view named `monday_report_unattributed_orders` was implemented.

The view identifies qualifying orders that cannot be matched to a known customer and makes their order count and value available for operational investigation.

The improvement works alongside the main `monday_customer_spending_report` view:

- The main report retains all known customers, including those with no qualifying purchases.
- Unmatched qualifying orders are exposed separately.
- No missing customer identities are invented.
- The original source records are not silently altered.

**Implementation location:** `sql/stages/04_monday_report.sql`.

## 3. Validation and reconciliation

The exception view was checked against the qualifying source-order population.

| Reconciliation measure | Verified result |
|---|---:|
| Qualifying source-order total | 380,566,270.90 |
| Main customer-report total | 380,138,602.03 |
| Unattributed qualifying orders | 155 |
| Distinct missing customer IDs | 146 |
| Unattributed order value | 427,668.87 |
| Unreconciled difference after including exceptions | 0.00 |

The reconciliation is:

`380,138,602.03 + 427,668.87 = 380,566,270.90`

The exception view therefore accounts for the difference between the customer report and the qualifying source-order total.

These results are recorded in `evidence/02_business_reconciliation.sql`.

## 4. Business value

This improvement provides three practical benefits:

1. **Reporting transparency:** Operations can see why the customer-level report does not include the entire qualifying source-order value.
2. **Data-quality accountability:** The unmatched records can be investigated without mixing them into known customer accounts.
3. **Financial reconciliation:** The exception value can be included when reconciling the customer report against qualifying source orders.

It also establishes a reusable pattern: records that cannot safely be attributed should be exposed as exceptions rather than silently discarded or assigned fabricated identities.

## 5. Limitations and operational considerations

The view identifies unmatched orders but cannot establish which customer should own them.

Resolution requires investigation of the source order and customer records by an authorised person.

The exception view should be monitored during reporting. If new unmatched orders appear, the responsible data-quality owner should investigate their source references and document any approved correction.

The reported value is an unattributed order value, not confirmed revenue loss.

## 6. Conclusion

Unattributed-order exception reporting extends the original customer-reporting solution by making incomplete customer attribution visible and measurable.

The implementation preserves the integrity of known customer records while allowing the customer report and source-order totals to reconcile exactly.
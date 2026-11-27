# Kloud Kart — Operations Decision Memo

**To:** Nana Adjei, Head of Operations
**Subject:** Improving inventory reliability, customer reporting and audit controls

## Executive summary

The database investigation identified weaknesses that affect inventory accuracy, customer reporting and the ability to investigate stock movements.

The solution introduces controls for concurrent order placement, customer-spending reporting, category-level low-stock visibility and inventory auditing. The implemented database changes passed the supplied concurrency tests and the principal reporting validations.

Historical data-quality issues remain visible and require controlled investigation rather than automatic correction.

## What we found

The investigation identified:

- **14 products with negative stock**, including an unexplained four-unit historical reconciliation difference for product 6295.
- **1,685 products at or below five units**, using five as a proposed low-stock threshold.
- **692 order-item records linked to missing orders.**
- **148 order-item records without unit prices**, affecting 147 orders.
- **2,279 fully priced orders with header totals that differ from their item lines.**
- **155 qualifying orders worth 427,668.87 that cannot be attributed to known customers.**

These issues affect stock confidence, financial reconciliation and the completeness of customer reporting.

## What we implemented and tested

**1. Safer order placement**

Stock is reserved through an atomic database operation. This prevents competing transactions from successfully purchasing more units than are available.

The unchanged supplied concurrency test passed all four tests. In the 400-buyer test, 50 buyers purchased the 50 available units, 350 attempts were refused and no errors occurred. The recorded execution time was 6.47 seconds.

**2. Customer-spending report**

The Monday report returns all 40,420 customers, including those with no qualifying purchases. It includes lifetime spending, order counts, monthly spending for 12 months, running monthly totals and customer ranking.

The latest verified full-report benchmark was approximately **3.88 seconds** with session-level tuning, compared with approximately 5.77 seconds under the default settings in that paired test.

**3. Category-level low-stock visibility**

The recursive category report handles nested categories, the identified hierarchy defects and unassigned products. Its latest recorded execution time was approximately 39 milliseconds.

The report accounts for all 1,685 products at or below the proposed five-unit threshold.

**4. Inventory audit controls**

New stock changes are recorded with before-and-after quantities, the actor, reason and transaction information. Sales movements can also be linked to their related orders.

## Decisions requested from Operations

1. **Approve the low-stock threshold:** Is five units suitable across all product categories, or should thresholds differ by product?
2. **Assign an inventory investigation owner:** Review negative stock balances and the unexplained discrepancy for product 6295.
3. **Assign a data-quality review owner:** Investigate unmatched customer orders, orphaned order items, missing unit prices and order-total differences.
4. **Approve an audit-note standard:** Require meaningful explanations for manual stock corrections and periodic review of inventory exceptions.

## Remaining limitations

The solution does not automatically repair historical records. Missing references, incomplete notes and reconciliation differences remain visible for investigation.

Performance measurements were collected in a local PostgreSQL Docker environment. They are useful evidence of the tested solution's performance, but they are not production service-level guarantees.

## Recommendation

Accept the implemented database controls as the proposed solution to the identified operational weaknesses, subject to review and approval of the outstanding business rules.

Prioritise the investigation of inventory exceptions and historical transaction inconsistencies before making changes to historical records. Monitor report execution and inventory exceptions as the business grows.

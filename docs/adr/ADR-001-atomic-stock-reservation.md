# ADR-001 — Atomic Stock Reservation and Overselling Prevention

## 1. Status

**Accepted and tested**

## 2. Context

Kloud Kart experienced overselling when two customers attempted to purchase the final available unit of a product at approximately the same time.

The underlying problem was the possibility of a race condition. If an application first reads the available stock and then performs a separate update, two concurrent requests may both read the same stock quantity before either request changes it.

For example, if a product has one unit remaining, two requests could independently observe that one unit is available. Without appropriate concurrency control, both requests might proceed, resulting in an order quantity greater than the available inventory.

The solution must prevent this situation while supporting the assignment's requirement to handle up to 400 concurrent orders targeting one product during a flash sale.

It must also ensure that stock changes and the corresponding order records remain consistent if an operation fails.

## 3. Decision drivers

The selected solution had to satisfy the following requirements:

- Prevent two customers from successfully purchasing the same final unit.
- Support concurrent requests without relying on application-side coordination.
- Reject requests when the available stock is insufficient.
- Keep stock reservation and order creation within the same database transaction.
- Record successful stock movements in the inventory audit trail.
- Work with the existing PostgreSQL infrastructure without introducing additional services.

## 4. Options considered

### Option A: Read stock, then update it

The application reads the product's stock quantity, checks whether enough stock exists and subsequently updates the record.

**Advantages**
- Straightforward to understand and implement.
- Separates stock validation from the update operation.

**Disadvantages**
- Two concurrent requests can read the same available quantity.
- A check performed before the update does not guarantee that the stock is still available.
- Additional locking or transaction management would be required to make the approach safe.

**Decision:** Rejected because the separate read and update create an opportunity for overselling.

### Option B: Application-side locking

The application coordinates competing purchase requests using locks before updating inventory.

**Advantages**
- Can coordinate requests handled by a particular application process.
- May be useful when several operations must be coordinated outside the database.

**Disadvantages**
- Correctness depends on every application process following the same locking mechanism.
- Different application instances may not share the same in-memory lock.
- The database remains vulnerable to changes made through other clients or processes that bypass the application lock.

**Decision:** Rejected because inventory integrity should be enforced at the database level.

### Option C: Conditional database update

PostgreSQL performs the stock reduction only when the requested quantity is still available.

**Advantages**
- Combines stock availability checking and stock reduction into one database operation.
- Uses PostgreSQL's row-level concurrency control.
- Prevents competing transactions from successfully reserving the same stock.
- Avoids the need for a separate application-side locking service.

**Disadvantages**
- Requires order placement to follow the database function's controlled transaction flow.
- Competing requests for the same product may have to wait for one another while the row is being updated.

**Decision:** Selected because it provides direct database-level protection and satisfies the project's infrastructure constraints.

## 5. Architectural decision

Stock reservation is implemented through the PostgreSQL function:

`place_order(p_customer_id bigint, p_product_id bigint, p_quantity integer)`

The function uses a conditional update equivalent to:

`UPDATE products
 SET stock_quantity = stock_quantity - p_quantity
 WHERE product_id = p_product_id
   AND stock_quantity >= p_quantity
 RETURNING price;`

The operation checks the available quantity and reduces stock as part of the same update.

When multiple transactions attempt to update the same product row, PostgreSQL coordinates access to that row. A competing transaction cannot successfully reduce stock using an outdated quantity that would violate the availability condition.

If the update does not return a product price, the requested stock was unavailable and the function returns an unsuccessful result with an out-of-stock message.

When the reservation succeeds, the function creates the corresponding order and order-item records within the same transaction.

The inventory audit trigger records the stock movement as part of that transaction. Consequently, a failure that rolls back the transaction also rolls back its associated stock change, order records and audit record.

## 6. Implementation details

The implementation is distributed across the following SQL stages:

| Component | Responsibility |
|---|---|
| `sql/stages/03_stop_overselling.sql` | Implements atomic stock reservation and order placement |
| `sql/stages/07_audit_trail.sql` | Integrates stock changes with the inventory audit mechanism |
| `place_order()` | Validates the purchase and performs stock reservation and order creation |
| `trg_product_stock_audit` | Detects qualifying product stock changes |
| `log_product_stock_change()` | Writes the corresponding inventory movement |

The audit trigger is configured to run after updates to `stock_quantity` when the old and new quantities differ.

This design avoids maintaining a separate manual audit insertion inside the order-placement function. Instead, the database trigger provides a common auditing mechanism for qualifying stock changes.

## 7. Consequences and trade-offs

### Positive consequences

- Competing purchase requests cannot collectively reserve more units than are available.
- Stock availability is checked at the point of modification rather than through a potentially stale earlier read.
- Order creation and stock reduction participate in the same transaction.
- Failed operations do not leave partially committed stock and order changes.
- Successful stock movements are captured by the audit trigger.
- The solution uses the existing PostgreSQL database and requires no additional infrastructure.

### Trade-offs and limitations

- Requests targeting the same product row may wait for one another during high contention.
- The database function must remain the controlled order-placement path; bypassing it could bypass its validation and order-creation rules.
- Performance under contention depends on transaction duration and the number of competing requests.
- The supplied concurrency tests demonstrate the tested scenarios but do not establish a production-wide throughput guarantee.

## 8. Validation and evidence

The implementation was tested using the supplied `M03_Resources/race_test.py` file. The supplied test file was not modified.

All four supplied tests passed.

| Test | Scenario | Verified result |
|---|---|---|
| 1 | Two buyers compete for the final unit over 25 rounds | Exactly one buyer succeeded in every round |
| 2 | 400 concurrent purchase attempts against 50 available units | 50 successful sales, 350 refusals, zero errors; completed in 6.47 seconds |
| 3 | A customer requests 10 units when only 3 are available | Request refused; stock remained at 3 |
| 4 | Twelve buyers compete for five available units | Five successful sales and five corresponding inventory movements |

The final supplied test-suite output was:

`PASSED — exactly one buyer gets the last unit, every time.`

Additional transaction and audit validation is documented in `evidence/03_solution_validation.sql`.

The concurrency and audit test results are documented in `evidence/04_concurrency_and_audit_validation.md`.

## 9. Future considerations

If order volume or transaction contention increases significantly, the team should monitor transaction duration, lock waits and database performance.

Any future changes to order placement must preserve the atomic stock-reservation condition and transactional relationship between stock changes, order records and audit records.

The database should remain the authoritative point for enforcing inventory availability, even if the application architecture changes.

## 10. Final decision

The conditional database update was selected because it addresses the overselling problem at the point where inventory is modified.

By combining PostgreSQL concurrency control, transactional order creation and trigger-based inventory auditing, the implementation provides a consistent approach to stock reservation without requiring additional infrastructure.
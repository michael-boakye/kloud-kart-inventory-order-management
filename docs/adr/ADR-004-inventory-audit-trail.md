# ADR-004 — Trigger-Based Inventory Audit Trail and Stock-Movement Traceability

## 1. Status

**Accepted and implemented.**

The inventory audit trail has been implemented in PostgreSQL using a single stock-change trigger and two controlled database functions:

- `public.log_product_stock_change()`
- `public.adjust_product_stock()`
- `public.place_order()`

The trigger is `trg_product_stock_audit` on `public.products`.

The implementation is documented in `sql/stages/07_audit_trail.sql` and was validated as part of the solution validation and concurrency testing.

## 2. Context

Kloud Kart needs a reliable record of changes to product stock.

Inventory can change for several reasons, including:

- Sales.
- Restocking.
- Customer returns.
- Stock corrections.
- Damaged goods.
- Stock-taking adjustments.

Without a dependable audit trail, it becomes difficult to establish why a product's stock quantity changed, how much stock was added or removed, what the previous quantity was, and which database session performed the change.

The existing `inventory_log` table already contained historical inventory movement records. However, it did not contain all the additional information required for the proposed audit process.

The solution needed to extend the existing table, capture future stock changes automatically, support controlled non-sale adjustments, and connect sales-related stock reductions to their corresponding orders.

A further requirement was that stock changes and their audit records must remain consistent. A stock update should not succeed while its corresponding audit record is missing.

The implementation also had to preserve historical records rather than fabricate missing information.

## 3. Decision drivers

The design was evaluated against the following requirements:

1. **Automatic capture:** record actual product stock changes without relying on application code to remember to insert audit records.
2. **Consistent logging:** use one logging mechanism for sales and non-sale stock movements.
3. **Movement traceability:** record the quantity changed, reason and explanatory note.
4. **Before-and-after visibility:** preserve the stock quantity before and after each movement.
5. **Actor identification:** record the database session user associated with the stock change.
6. **Transaction traceability:** record the database transaction ID.
7. **Order linkage:** connect sale-related inventory movements to their corresponding orders.
8. **Input validation:** reject invalid adjustment quantities, reasons, directions and notes.
9. **Concurrency safety:** protect stock adjustments from conflicting updates.
10. **Transaction integrity:** ensure a failed order or adjustment does not leave an incomplete stock movement or audit record.
11. **Historical preservation:** retain existing inventory records without inventing unavailable historical details.
12. **Compatibility:** implement the solution using the existing PostgreSQL database.

## 4. Options considered

### Option A — Require every application operation to insert an audit row manually

Each application function or SQL statement would update stock and then insert a corresponding inventory log record.

**Rejected because:**

- Every stock-changing operation would need to implement the same logging logic.
- A new stock-changing operation could accidentally omit the audit insert.
- Different code paths could produce inconsistent audit records.
- Multiple logging implementations would increase maintenance effort.

### Option B — Use separate triggers for sales, restocks and corrections

Create a different database trigger for each type of inventory movement.

**Rejected because:**

- Several triggers would have to maintain overlapping logging logic.
- Changes to the audit structure would require updating multiple trigger functions.
- Different movement paths could gradually produce inconsistent records.

### Option C — Use one trigger for all actual stock changes

Create one trigger that records every actual change to `products.stock_quantity`. Controlled functions supply transaction-local metadata describing the movement.

**Selected because:**

- Every qualifying stock update passes through the same logging mechanism.
- Sales and non-sale adjustments use a consistent audit structure.
- The trigger records before-and-after quantities directly from the database update.
- The controlled functions can provide meaningful movement reasons and notes.
- Audit insertion participates in the same database transaction as the stock change.

### Option D — Rely only on historical inventory logs

Continue using the existing inventory log without adding automatic capture for future changes.

**Rejected because:**

- It would not guarantee that new stock changes are recorded.
- It would not provide the additional traceability fields required.
- It would leave the original audit completeness problem unresolved.

## 5. Architectural decision

Implement a single PostgreSQL `AFTER UPDATE OF stock_quantity` trigger on the products table.

The trigger executes `public.log_product_stock_change()` whenever a product's stock quantity actually changes.

Two controlled functions provide the supported operational interfaces:

- `adjust_product_stock()` handles non-sale stock movements.
- `place_order()` handles sales and their associated stock reductions.

Both functions supply transaction-local metadata for the trigger. Neither function manually inserts a second inventory log row.

The trigger is responsible for creating the audit record. The calling function can then retrieve the generated audit ID and, for sales, associate it with the order.

This design centralizes audit creation and reduces the risk of duplicate or inconsistent logging.

## 6. Implementation details

### 6.1 Extend the existing inventory log table

The implementation adds five columns to `public.inventory_log`:

| Column | Purpose |
|---|---|
| `stock_before` | Stock quantity immediately before the change |
| `stock_after` | Stock quantity immediately after the change |
| `performed_by` | Database session user associated with the operation |
| `order_id` | Associated order for a sale movement |
| `transaction_id` | Database transaction identifier |

The existing inventory log structure is retained. The implementation adds information rather than replacing historical records.

Historical rows are preserved. Where the original source does not contain the new information, the additional fields remain `NULL`.

### 6.2 Create the central audit trigger function

The function `public.log_product_stock_change()` performs the actual audit insertion.

It first checks whether the new stock quantity differs from the old quantity. If there is no actual change, it returns without creating an audit record.

It then reads three transaction-local settings:

- `app.inventory_reason`
- `app.inventory_note`
- `app.last_inventory_log_id`

The first two contain metadata supplied by the controlled stock-changing function.

If no reason has been supplied, the trigger uses:

`adjustment`

If no note has been supplied, it uses:

`Stock changed through a direct database update`

This means that direct SQL updates are still captured, although their reason is generic rather than a verified business explanation.

The trigger inserts one row into `public.inventory_log`, recording:

- Product ID.
- Quantity difference.
- Movement reason.
- Timestamp.
- Explanatory note.
- Previous stock quantity.
- New stock quantity.
- `SESSION_USER`.
- `txid_current()`.

The inserted audit record's ID is saved in `app.last_inventory_log_id` so the calling function can retrieve it within the current transaction.

### 6.3 Install the stock-change trigger

The trigger is named:

`trg_product_stock_audit`

It is installed on:

`public.products`

Its configuration is:

- Event: `UPDATE OF stock_quantity`
- Timing: `AFTER`
- Scope: `FOR EACH ROW`
- Condition: old and new stock quantities must be different.
- Function: `public.log_product_stock_change()`

The `AFTER` timing means that the trigger records the result of the stock update, allowing it to capture both the old and new values.

The condition prevents unnecessary audit records when an update does not actually change stock.

### 6.4 Control non-sale stock movements

The function `public.adjust_product_stock()` handles restocks, returns, corrections, damage and stock-taking adjustments.

It accepts:

- Product ID.
- Quantity change.
- Movement reason.
- Explanatory note.

Supported reasons are:

- `restock`
- `return`
- `correction`
- `damage`
- `stock_take`

The function normalizes the supplied reason using lowercase and trimming before validating it.

It also enforces movement-direction rules:

| Movement reason | Permitted direction |
|---|---|
| Restock | Positive |
| Return | Positive |
| Damage | Negative |
| Correction | Positive or negative |
| Stock take | Positive or negative |

The function rejects a missing product ID, zero or null quantity, missing reason, unsupported reason, invalid movement direction and an explanatory note shorter than five characters after trimming.

### 6.5 Protect adjustments with row locking

Before calculating the new stock quantity, `adjust_product_stock()` selects the product row using `FOR UPDATE`.

This locks the selected row while the transaction performs the adjustment, preventing another transaction from modifying that same product row concurrently without first resolving the lock.

The new quantity is calculated using `BIGINT` arithmetic to avoid intermediate integer overflow.

The function rejects adjustments that would:

- Make stock negative.
- Exceed the maximum supported PostgreSQL `INTEGER` value of 2,147,483,647.

After validation, the function supplies the movement reason and note to the trigger and updates the product stock.

The trigger creates the audit record automatically.

The function then checks that the trigger generated an audit ID. If no audit record was created, it raises an exception rather than returning a successful adjustment.

Finally, it clears the transaction-local metadata and returns the new stock quantity.

### 6.6 Connect sales to the audit trail

The existing `public.place_order()` function is updated to use the same audit trigger.

It first validates the requested quantity and confirms that the customer exists.

It then supplies the trigger with:

- Reason: `sale`
- Note: `Stock reserved for order placement`

The function reserves stock using a conditional update:

`UPDATE public.products SET stock_quantity = stock_quantity - p_quantity WHERE product_id = p_product_id AND stock_quantity >= p_quantity`

The operation returns the product price only when a matching product has sufficient stock.

This is the atomic stock-reservation operation. PostgreSQL coordinates concurrent updates to the product row and rechecks the stock condition when a conflicting update is resolved.

If the product does not exist or stock is insufficient, the function returns an unsuccessful result with the message `out of stock`.

For a successful reservation, the function:

1. Checks that the product price is not null.
2. Creates the order.
3. Creates the corresponding order item.
4. Retrieves the audit record generated by the trigger.
5. Updates that audit record with the newly created order ID.
6. Confirms that the audit record was successfully linked.
7. Clears the transaction-local metadata.
8. Returns a successful order result.

The function does not insert another inventory log record. The trigger remains the single source of audit insertion.

### 6.7 Preserve transaction integrity

The stock update, trigger-created audit record, order, order item and audit-to-order linkage participate in the same database transaction.

This is important because a sale must not leave only some of its records committed.

For example, if the product has no price or the audit record cannot be linked to the order, the function raises an exception.

The exception allows the transaction to roll back the earlier stock update and trigger-created audit record along with the other order changes.

The same principle applies to controlled adjustments: if the required audit record is not created, the function raises an exception rather than treating the stock update as successful.

The functions use transaction-local configuration settings, so their metadata is scoped to the transaction rather than being intended as permanent session configuration.

### 6.8 Preserve historical audit information

The implementation does not fabricate information for historical inventory records.

The original data contains 120 inventory log records referencing 111 product IDs that are absent from the products table.

These records are preserved. The solution does not invent replacement products or attempt to reconstruct unavailable stock quantities, actors or order links.

The additional audit fields remain null where the original records do not provide the information.

This preserves the distinction between historical evidence and information captured by the new implementation.

## 7. Consequences and trade-offs

### Benefits

- One trigger captures actual product stock changes.
- Sales and non-sale adjustments use a common audit mechanism.
- Before-and-after stock quantities are recorded.
- The quantity change and movement reason are stored.
- The database session user and transaction ID are captured.
- Sales-related audit records can be traced to their orders.
- Controlled adjustment functions validate movement details.
- Row locking protects manual adjustments against concurrent changes.
- Failed operations can roll back stock and audit changes together.
- Historical records remain preserved without fabricated information.
- Direct stock updates are still captured, even when they bypass the controlled functions.

### Trade-offs and limitations

- Direct SQL updates receive a generic `adjustment` reason and default note unless transaction-local metadata is supplied. This provides capture but not necessarily a meaningful explanation.
- `SESSION_USER` identifies the database session user, not automatically the human employee who initiated an operation. If multiple employees share a database account, additional application-level identity controls would be required.
- The audit trigger is attached to updates of `stock_quantity`. It does not independently audit changes to unrelated product fields.
- The audit table is not made immutable by this implementation. Separate permissions and controls would be required to prevent unauthorized modification or deletion of historical audit rows.
- Historical records cannot be enriched with information that was never captured.
- Transaction IDs support correlation with database transactions but should not be treated as permanent business transaction identifiers.
- The current design relies on controlled functions for meaningful reason and note validation. Database permissions should restrict uncontrolled stock changes in a production deployment.

## 8. Validation and evidence

The implementation was reviewed and validated through the supplied project validation and concurrency tests.

### Trigger and audit structure

Validation confirmed:

- The trigger `trg_product_stock_audit` exists and is enabled.
- The trigger is attached to `public.products`.
- The trigger function is `log_product_stock_change()`.
- The trigger is configured for stock quantity updates.
- The audit table includes the new traceability columns.
- There is one audit insertion point in the trigger function rather than separate manual inserts in the two controlled functions.

### Controlled adjustment validation

The adjustment function was checked for invalid input handling, including:

- Missing or invalid product information.
- Zero or null quantity changes.
- Unsupported movement reasons.
- Invalid movement directions.
- Missing or insufficient explanatory notes.
- Adjustments that would make stock negative.
- Adjustments that exceed the supported integer range.

The validation also covered successful stock changes and the corresponding audit record.

### Order and concurrency validation

The supplied race test suite was executed against the implemented order-reservation logic.

The documented results include:

- In 25 rounds of two buyers competing for one remaining unit, exactly one buyer succeeded in each round.
- In 400 concurrent attempts against 50 available units, 50 were sold and 350 were refused.
- The 400-attempt test completed without reported errors in 6.47 seconds.
- An attempt to purchase 10 units when only 3 were available was refused without reducing stock.
- In a separate test with 12 buyers competing for 5 units, 5 sales succeeded and 5 inventory movements were recorded.

The concurrency tests demonstrate that the stock-reservation operation prevents overselling under the tested conditions.

They do not, by themselves, establish every possible audit permission or security property.

### Transaction and audit validation

The solution validation also checked:

- Audit records for actual stock changes.
- Rejection of invalid adjustments.
- No stock or audit change after an unsuccessful out-of-stock request.
- Transaction rollback behaviour.
- The association between sale audit records and their orders.

**Evidence locations:**

- `sql/stages/07_audit_trail.sql`
- `evidence/03_solution_validation.sql`
- `evidence/04_concurrency_and_audit_validation.md`
- `M03_Resources/race_test.py`

The supplied race test file was retained unchanged.

## 9. Future considerations

1. **Restrict direct stock updates:** grant routine application users permission to execute the controlled stock functions rather than allowing unrestricted direct stock updates.
2. **Capture employee identity:** introduce a trusted application-level identity mechanism if the business needs to identify individual employees rather than shared database accounts.
3. **Protect audit history:** introduce appropriate permissions and administrative controls to prevent unauthorized audit modification or deletion.
4. **Standardize movement notes:** define operational guidance for useful notes covering restocks, returns, damage, corrections and stock-taking.
5. **Investigate historical orphan records:** review the 120 historical inventory log records referencing 111 missing product IDs without fabricating replacement data.
6. **Monitor audit completeness:** periodically compare actual stock changes with corresponding audit records.
7. **Review retention requirements:** establish how long inventory audit records must be retained and how they should be archived.
8. **Test operational permissions:** validate the trigger and controlled functions under the actual production database roles before deployment.

These are future recommendations. They are not claims that additional security or identity controls have already been implemented.

## 10. Final decision

The single trigger-based audit approach is accepted because it centralizes the recording of actual product stock changes and provides a consistent mechanism for sales, restocks, returns, corrections, damage and stock-taking adjustments.

The controlled functions supply movement context, validate stock changes and ensure that the trigger-created audit record is available before reporting success.

The order-placement function uses the same trigger and links the resulting sale movement to the order without creating a duplicate audit row.

The implementation preserves historical records, handles failed operations through transaction rollback and has been validated alongside the stock-reservation concurrency tests.

The solution therefore provides a stronger and more consistent inventory audit foundation within the existing PostgreSQL environment, while leaving additional identity, permissions and audit-protection controls as future production considerations.
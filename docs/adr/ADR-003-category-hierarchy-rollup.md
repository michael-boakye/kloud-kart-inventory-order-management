# ADR-003 — Recursive Category Hierarchy and Low-Stock Rollup

## 1. Status

**Accepted and implemented.**

The recursive category low-stock rollup has been implemented as the PostgreSQL view `public.category_low_stock_rollup`.

The implementation is in `sql/stages/05_category_rollup.sql` and has been validated against the supplied Kloud Kart dataset.

The design handles normal category hierarchies, missing parent references, circular parent relationships and products without category assignments. It does not modify the original category or product records.

## 2. Context

Kloud Kart needs to identify products with low stock and understand where those products sit within its category structure.

A simple category-level stock report would not be sufficient because categories can have parent and child relationships. A product assigned to a lower-level category should also contribute to the stock position of its parent categories.

For example, if a category called Electronics contains child categories for phones and laptops, management should be able to see low-stock products within each child category and the combined position at the Electronics level.

The supplied category data also contains structural problems:

- Some categories reference a parent category that does not exist.
- At least one circular parent relationship exists.
- Some products have no category assignment.
- The hierarchy is not guaranteed to have a fixed depth.

The solution therefore needs to traverse the hierarchy recursively, avoid infinite loops, preserve products with missing category assignments and prevent reporting totals from being misunderstood or double-counted.

The assignment also requires the solution to work within the existing PostgreSQL environment without introducing new infrastructure.

## 3. Decision drivers

The design was evaluated against the following requirements:

1. **Hierarchical completeness:** include products from descendant categories when calculating a parent category's low-stock position.
2. **Flexible depth:** support category hierarchies without assuming a fixed number of levels.
3. **Cycle safety:** prevent circular parent relationships from causing infinite recursive traversal.
4. **Missing-parent handling:** retain categories whose parent references cannot be resolved.
5. **Unassigned-product visibility:** report products without category assignments separately rather than silently excluding them.
6. **No source-data destruction:** handle structural problems in the reporting logic without changing original category or product records.
7. **Stock visibility:** identify low-stock, zero-stock and negative-stock products separately.
8. **No misleading totals:** make it clear that category subtree totals overlap and must not all be added together.
9. **Performance:** produce the rollup efficiently enough for the operational reporting requirement.

## 4. Options considered

### Option A — Report stock by category without hierarchy traversal

Group products by their directly assigned category and calculate the low-stock count.

**Rejected because:**

- Parent categories would not include products assigned to their descendants.
- Management would need to combine several category reports manually.
- The report would not provide a complete hierarchical view.

### Option B — Hardcode a fixed number of category levels

Write separate joins for the expected levels, such as department, category and subcategory.

**Rejected because:**

- The solution would depend on a fixed hierarchy depth.
- Adding another level would require rewriting the SQL.
- It would not satisfy the requirement to support an unknown number of levels.

### Option C — Modify the original category records to repair the hierarchy

Update missing parent references and circular relationships directly in the source category table.

**Rejected because:**

- The supplied data does not establish the intended parent for every broken relationship.
- Choosing replacement relationships without evidence could introduce incorrect business classifications.
- Reporting should not silently rewrite source records as a side effect.

### Option D — Use recursive traversal with a reporting-only hierarchy

Detect cycles, create a safe parent relationship for reporting, recursively identify descendants and aggregate low-stock products.

**Selected because:**

- Recursive SQL supports variable hierarchy depth.
- Cycles can be detected and handled explicitly.
- Missing parents can be treated as reporting roots.
- The original source records remain unchanged.
- Products without category assignments can be reported separately.
- Parent-level totals can include descendant products.

## 5. Architectural decision

Implement `public.category_low_stock_rollup` as a recursive PostgreSQL view.

The view uses a sequence of common table expressions (CTEs) to:

1. Inspect category parent chains and identify cycles.
2. Determine a reporting-safe parent relationship.
3. Build the category ancestor-descendant relationships recursively.
4. Identify products meeting the low-stock threshold.
5. Aggregate low-stock products for every category and its descendants.
6. Add a separate reporting row for products without category assignments.

The adopted reporting threshold is:

`stock_quantity <= 5`

Negative stock and zero stock are included in the low-stock count but are also reported as separate measures.

**Important business qualification:** the threshold of five is a proposed reporting assumption for this implementation. It has not been established as an approved Kloud Kart stock-replenishment policy. Management should confirm the appropriate threshold before treating it as an operational rule.

## 6. Implementation details

### 6.1 Detect parent-chain cycles

The `parent_walk` recursive CTE follows the parent relationship for each category.

It begins with every category as a starting point and records:

- The starting category ID.
- The category currently being visited.
- Its parent ID.
- The sequence of visited category IDs.
- Whether a cycle has been detected.

The `path` array records the traversal history.

During recursion, the SQL checks whether the next parent category already exists in the current path. If it does, a cycle has been detected.

The recursion stops for that path once a cycle is detected. This prevents the parent walk from continuing indefinitely.

### 6.2 Determine a consistent cycle-breaking point

The `cycle_breaks` CTE identifies the members of each detected cycle and selects the lowest category ID.

That category is selected as the logical reporting root for the cycle.

For the supplied dataset, the circular relationship is:

- Category 9001 references category 9002.
- Category 9002 references category 9001.

The lowest ID, 9001, is selected as the reporting root.

This is a deterministic technical rule. It does not establish that category 9001 is the correct business parent; it simply provides a consistent way to make the reporting hierarchy traversable.

### 6.3 Build reporting-only parent relationships

The `reporting_categories` CTE creates a safe parent relationship without updating the original `categories` table.

It applies two important rules:

**Circular relationships**

If a category is selected as a cycle-breaking root, its reporting parent is set to `NULL`.

**Missing parents**

If a category references a parent ID that does not exist in the categories table, its reporting parent is also set to `NULL`.

All other valid parent relationships are retained.

This means that malformed relationships are handled in the reporting view rather than by silently changing source data.

For the supplied data, category 9003 references missing parent 8999 and is treated as a reporting root.

### 6.4 Build the ancestor-descendant hierarchy

The `category_tree` recursive CTE starts with every category as both its own ancestor and descendant.

It then follows the reporting parent relationship to identify child categories.

For each relationship, it records:

- `ancestor_id`: the category whose subtree is being calculated.
- `descendant_id`: the category being included in that subtree.
- `path`: the sequence of visited category IDs.

The path check prevents a category from being visited twice in the same traversal.

This approach supports category hierarchies of variable depth without writing a separate join for each level.

Each category's subtree can therefore include products assigned directly to that category and products assigned to any of its descendants.

### 6.5 Apply the low-stock rule

The `low_stock_products` CTE filters the products table using:

`stock_quantity <= 5`

This includes:

- Negative stock quantities.
- Zero stock quantities.
- Positive stock quantities from one through five.

The view also calculates separate counts for negative stock and zero stock.

This distinction matters because a product with negative stock may indicate an inventory-control problem, while zero stock indicates no available units. Both are operationally important, but they are not identical conditions.

### 6.6 Aggregate category subtrees

The `category_rollup` CTE joins the recursive category relationships to the low-stock product set.

For each category, it calculates:

- The total number of low-stock products in its subtree.
- The number of products with negative stock.
- The number of products with zero stock.
- A JSON array containing the affected product IDs, names and stock quantities.

The JSON aggregation is ordered by stock quantity and product name to make the output easier to inspect consistently.

A left join is used so that categories with no low-stock products remain in the report.

`COUNT(l.product_id)` ensures that a category with no matching low-stock products receives a count of zero rather than counting the null row created by the left join.

### 6.7 Preserve unassigned products

The `unassigned_products` CTE handles products whose `category_id` is `NULL`
or cannot be resolved in the `categories` table.

These products are not included in the category hierarchy because they have no valid category relationship to traverse.
This also includes products with a category ID that cannot be resolved in the categories table.

Instead, they are aggregated into a separate row named:

`Unassigned products`

The row includes the same low-stock, negative-stock, zero-stock and product-detail fields as the category rows.

This prevents products without category assignments from disappearing from the report.

### 6.8 Combine the reporting results

The final query uses `UNION ALL` to combine:

- The category subtree rollups.
- The separate unassigned-products row.

For the supplied dataset, the view returns 95 rows:

- 94 category rows.
- 1 unassigned-products row.

This provides one consistent reporting structure for both assigned and unassigned products.

### 6.9 Prevent double-counting

A category's count includes low-stock products assigned to its descendants.

Consequently, the same product may appear in the totals for its own category, its parent and higher-level ancestors.

These are intentional overlapping subtree totals, not duplicate product records.

For an overall low-stock total, the correct approach is to add the non-overlapping root-category totals and the separate unassigned-products total. Adding all 94 category rows together would double-count products that belong to multiple ancestor subtrees.

The validated root-level and unassigned totals are:

- Root category low-stock products: 1,673.
- Unassigned low-stock products: 12.
- Combined low-stock products: 1,685.

This reconciles with the source product-level count.

## 7. Consequences and trade-offs

### Benefits

- Supports category hierarchies of variable depth.
- Includes descendant products in parent-category reporting.
- Detects circular parent relationships before building the reporting hierarchy.
- Handles missing parents without deleting or rewriting source records.
- Retains products without category assignments.
- Separates negative stock and zero stock from the overall low-stock count.
- Provides product-level details in JSON arrays.
- Produces a reusable database view.
- Avoids double-counting when totals are taken from non-overlapping roots.

### Trade-offs and limitations

- The cycle-breaking rule uses the lowest category ID. This is deterministic, but it is not a substitute for business confirmation of the intended category hierarchy.
- Treating a missing-parent category as a reporting root preserves visibility but does not repair the underlying reference.
- The threshold of five is an assumption and must be approved before it is used as a formal replenishment policy.
- Category subtree totals overlap by design. Users must understand which rows can be added together.
- The recursive view calculates its results when queried. It is not a materialized snapshot.
- The view reports the stock quantity available in the products table. It does not independently establish whether that quantity is physically correct.
- The JSON product lists can make results larger when many products fall below the threshold.

## 8. Validation and evidence

The implementation was checked against the supplied Kloud Kart data.

### Category hierarchy

- Total categories: 94.
- Root categories in the original hierarchy: 7.
- Categories reachable from valid roots under the original relationships: 91.
- Maximum observed hierarchy depth: 4.
- Special structural cases: one missing-parent category and two categories involved in a cycle.

The reporting logic handles these structural cases without modifying the source category records.

### Rollup output

- Category rows: 94.
- Unassigned-products rows: 1.
- Total view rows: 95.
- Products scanned: 4,023.
- Low-stock products: 1,685.
- Negative-stock products: 14.
- Zero-stock products: 577.

### Reconciliation

The root-category totals and unassigned-products total reconcile as follows:

| Reporting group | Low-stock products |
|---|---:|
| Root categories | 1,673 |
| Unassigned products | 12 |
| Combined total | 1,685 |

The combined total matches the source product-level count for the adopted `stock_quantity <= 5` rule.

### Performance

The recorded category rollup benchmark was approximately 38.674 milliseconds.

The measured execution returned 95 rows, processed the 4,023-product dataset and used 52 shared buffer hits, with no temporary I/O reported in that measurement.

This is an observed local benchmark, not a guaranteed execution time for larger datasets or different server workloads.

**Evidence locations:**

- `sql/stages/05_category_rollup.sql`
- `evidence/01_source_and_data_quality.sql`
- `evidence/03_solution_validation.sql`
- `docs/performance_measurement.md`

## 9. Future considerations

1. **Confirm the stock threshold:** obtain management approval for the low-stock threshold and determine whether different product categories require different thresholds.
2. **Repair category references:** investigate missing parent IDs and circular relationships with the appropriate business owners before making source-data corrections.
3. **Improve category governance:** introduce validation for new category records so that invalid parent references and cycles are prevented.
4. **Monitor unassigned products:** track the number of products without category assignments and establish an ownership process for resolving them.
5. **Monitor negative stock:** investigate products with negative stock separately from ordinary low-stock products.
6. **Review reporting performance:** repeat the benchmark as the product and category datasets grow.
7. **Consider reporting presentation:** provide a management-facing summary that clearly distinguishes root-category totals from overlapping child-category totals.

These are recommendations for future improvement. They are not claims that additional controls have already been implemented.

## 10. Final decision

The recursive PostgreSQL view is accepted because it provides a flexible category hierarchy rollup while preserving the original source records.

The design explicitly handles missing parents, circular relationships and unassigned products. It also distinguishes negative stock and zero stock from the broader low-stock measure.

The 95-row result and the reconciliation of 1,685 low-stock products demonstrate that the implementation accounts for the supplied categories and products under the adopted reporting rules.

The threshold and logical hierarchy repairs remain reporting assumptions that should be confirmed through business data governance rather than treated as permanent corrections to the source data.
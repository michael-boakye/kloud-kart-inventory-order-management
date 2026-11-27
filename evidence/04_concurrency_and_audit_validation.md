# Evidence 04 — Concurrency and Inventory Audit Validation

## Purpose

This evidence records the previously completed execution of the supplied
concurrency test suite against the Kloud Kart PostgreSQL solution.

The test file was supplied as:

`M03_Resources/race_test.py`

The original test file was inspected but not modified.

## Test method

The test suite uses separate database connections and Python threads.
A threading barrier releases concurrent purchase attempts together,
allowing the database operation to be tested under contention.

The configured test volumes are:

- Test 1: 25 rounds, two buyers competing for one unit per round.
- Test 2: 400 concurrent buyers competing for 50 units.
- Test 3: One buyer requests 10 units when only 3 are available.
- Test 4: 12 concurrent buyers compete for 5 units, followed by an
  inventory audit-record check.

## Recorded execution results

| Test | Scenario | Recorded result | Outcome |
|---|---|---|---|
| 1 | Repeated last-unit race | 25 of 25 rounds passed. Exactly one buyer succeeded in each round; stock ended at zero, one order was created, and no errors occurred. | PASS |
| 2 | Flash-sale contention | 400 concurrent attempts against 50 units. 50 sold, 350 refused, zero errors. Recorded execution time: 6.47 seconds. | PASS |
| 3 | Excessive quantity request | A request for 10 units against stock of 3 was refused. Stock remained at 3. | PASS |
| 4 | Audit trail after contention | Five units sold and five inventory movements were recorded. | PASS |

The supplied test suite printed its final success message:

`PASSED — exactly one buyer gets the last unit, every time.`

## What the results demonstrate

1. Conditional stock updates prevent two concurrent buyers from purchasing
   the same final unit.
2. The database does not sell more units than are available during the
   tested flash-sale workload.
3. A refused purchase does not reduce available stock.
4. Successful stock movements are represented in the inventory audit log.

## Evidence limitations

- These results document the previously completed test execution; the
  tests were not rerun while preparing this evidence record.
- The 400-buyer test is evidence for the tested workload, not proof of
  unlimited concurrency capacity.
- Test 4 checks that the number of recorded inventory movements is at
  least the number of successful sales. It does not independently prove
  every audit field's correctness; the database structure and trigger
  are inspected separately in Evidence 03.

## Source files

- `M03_Resources/race_test.py`
- `sql/stages/03_stop_overselling.sql`
- `sql/stages/07_audit_trail.sql`
- `evidence/03_solution_validation.sql`

## Status

Previously executed concurrency and audit tests: all four passed.

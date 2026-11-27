# Kloud Kart Inventory and Order Management

## Project Overview

This project develops a PostgreSQL-based inventory and order management solution for Kloud Kart Ltd., an Accra-based e-commerce business.

The business operates with a growing volume of orders and an existing database containing customer, product, order, category and inventory movement records. Its operational challenges include overselling during concurrent purchases, slow customer spending reports, limited visibility into low stock across product categories, and insufficient inventory movement traceability.

The objective is to address these problems using the existing PostgreSQL database, without introducing additional infrastructure.

The solution focuses on transaction safety, reporting accuracy, recursive category analysis, inventory auditing and measurable query performance.

## Business Problems Addressed

The project addresses four primary requirements:

1. **Prevent overselling:** Ensure that concurrent customers cannot purchase more units than are available.
2. **Improve customer spending reports:** Produce customer lifetime spending, order counts, trailing 12-month spending, running monthly totals and customer rankings.
3. **Improve low-stock visibility:** Aggregate low-stock products through a category hierarchy of unknown depth, while handling missing parents and circular relationships.
4. **Establish inventory traceability:** Record stock movements with before-and-after quantities, reasons, notes, database session information and related order references.

## Solution Summary

### 1. Atomic Stock Reservation

The `place_order()` database function uses a conditional stock update to reserve inventory atomically.

The update only succeeds when the requested quantity is available. This prevents two concurrent transactions from both successfully reserving the same remaining units.

Order creation, order-item insertion and the associated inventory audit record are handled within the same transaction.

### 2. Customer Spending Report

The project creates the `monday_customer_spending_report` view.

It includes:
- All 40,420 customers, including customers without qualifying orders.
- Lifetime qualifying spending and order counts.
- Monthly spending across a trailing 12-month reporting window.
- Running monthly spending totals.
- Customer rankings and top-100 identification.

The report uses the statuses `complete`, `completed` and `shipped` as qualifying statuses. Pending, cancelled, canceled and refunded orders are excluded.

Qualifying orders with missing order dates remain included in lifetime spending and order counts but are excluded from monthly spending and running monthly totals because they cannot be assigned to a reporting month. Consequently, lifetime figures may not equal the sum of the monthly figures. The number and value of affected qualifying orders have not yet been separately quantified.

A separate view, `monday_report_unattributed_orders`, identifies qualifying orders whose customer records are missing, allowing the report to be reconciled against the source order data.

### 3. Recursive Category Low-Stock Rollup

The `category_low_stock_rollup` view uses recursive SQL to aggregate low-stock products through the category hierarchy.

The implemented reporting threshold is stock quantity less than or equal to five units.

The solution also:
- Handles categories with missing parent references.
- Detects circular category relationships.
- Breaks cycles logically for reporting without modifying the original category records.
- Reports products without an assigned category separately.
- Reports products with category IDs that cannot be resolved separately.
- Separates negative, zero and other low-stock quantities.

Category subtree totals overlap. They should not be added together across every category row. Root-category totals and the separate unassigned-products row provide the non-overlapping reporting view.

### 4. Inventory Audit Trail

The audit implementation uses a stock-update trigger and supporting database functions.

It records:
- Product identifier.
- Quantity change.
- Stock quantity before and after the update.
- Movement reason and note.
- Database session user.
- Transaction identifier.
- Related order identifier where applicable.

The `adjust_product_stock()` function validates controlled inventory adjustments. The order-placement function records sales through the same trigger-based audit mechanism.

## Technology and Tools

| Component | Technology |
|---|---|
| Database | PostgreSQL 18 |
| Database execution | PostgreSQL `psql` client |
| Database environment | Docker |
| Query language | SQL / PL/pgSQL |
| Concurrency validation | Python and PostgreSQL connections |
| PostgreSQL Python driver | psycopg2-binary |
| Version control | Git |
| Development environment | Visual Studio Code |
| Operating environment | Windows with PowerShell |

The solution was developed and validated against PostgreSQL 18.7 running in Docker.

## Repository Structure

```text
Kloud-Kart-Inventory-and-Order-Management/
│
├── .gitignore
├── README.md
├── requirements.txt
│
├── docs/
│   ├── adr/
│   │   ├── ADR-001-atomic-stock-reservation.md
│   │   ├── ADR-002-customer-spending-report.md
│   │   ├── ADR-003-category-hierarchy-rollup.md
│   │   ├── ADR-004-inventory-audit-trail.md
│   │   ├── README.md
│   │   └── template.md
│   │
│   ├── client_memo.md
│   ├── data_findings.md
│   ├── improvement_beyond_brief.md
│   └── performance_measurement.md
│
├── evidence/
│   ├── 01_source_and_data_quality.sql
│   ├── 02_business_reconciliation.sql
│   ├── 03_solution_validation.sql
│   └── 04_concurrency_and_audit_validation.md
│
├── M03_Resources/
│   ├── schema.sql
│   ├── load.sql
│   ├── race_test.py
│   └── data/                         # Local source data; excluded from Git
│       ├── categories.csv
│       ├── products.csv
│       ├── customers.csv
│       ├── orders.csv
│       ├── order_items.csv
│       └── inventory_log.csv
│
└── sql/
    ├── run_all.sql
    └── stages/
        ├── 01_load_and_look.sql
        ├── 02_diagnose.sql
        ├── 03_stop_overselling.sql
        ├── 04_monday_report.sql
        ├── 05_category_rollup.sql
        ├── 06_performance.sql
        ├── 07_audit_trail.sql
        └── 08_write_up.sql
```

The six supplied CSV extracts are intentionally excluded from Git because they contain customer and business data. A fresh clone therefore requires the authorised source CSV files to be supplied separately in `M03_Resources/data/` before loading the database.

## Database Setup and Reproduction

This section explains how to prepare a fresh local copy of the project on Windows using PowerShell, Python and Docker Desktop.

The documented workflow uses Docker's PostgreSQL client inside the container. A separate PostgreSQL server or Windows `psql` installation is not required.

### Prerequisites

Install or have access to:

- Git.
- Python 3.12 or later.
- Docker Desktop with Linux containers enabled.
- Visual Studio Code or another code editor.
- The six authorised Kloud Kart CSV extracts.

Docker Desktop must be running before starting the database.

### 1. Clone the repository

Open PowerShell and run:

```powershell
git clone <REPOSITORY_URL>
Set-Location ".\<REPOSITORY_FOLDER>"
```

Replace `<REPOSITORY_URL>` with the actual Git repository URL and `<REPOSITORY_FOLDER>` with the directory created by Git.

### 2. Create the Python environment

Create a virtual environment in the project root:

```powershell
py -m venv .venv
```

Activate it:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\.venv\Scripts\Activate.ps1
```

Install the required Python dependency:

```powershell
python -m pip install --upgrade pip
python -m pip install -r requirements.txt
```

Verify the installation:

```powershell
python -m pip show psycopg2-binary
```

The dependency is used by the supplied Python concurrency test.

### 3. Provide the authorised source data

The source CSV files are not included in the Git repository.

Obtain the authorised extracts and place all six files in:

```text
M03_Resources/data/
```

The directory must contain:

| File | Description |
|---|---|
| `categories.csv` | Product category hierarchy |
| `products.csv` | Product and stock records |
| `customers.csv` | Customer records |
| `orders.csv` | Order records |
| `order_items.csv` | Individual order lines |
| `inventory_log.csv` | Historical inventory movements |

Do not commit these source extracts to Git.

### 4. Start a fresh PostgreSQL Docker container

For a fresh installation, set a database password for the current PowerShell session:

```powershell
$securePassword = Read-Host "Enter a database password" -AsSecureString
$env:POSTGRES_PASSWORD = [System.Net.NetworkCredential]::new("", $securePassword).Password
```

Start PostgreSQL 18:

```powershell
docker run -d `
  --name kloudkart-postgres `
  --restart unless-stopped `
  -e POSTGRES_DB=kloudkart `
  -e POSTGRES_USER=kloudkart_user `
  -e POSTGRES_PASSWORD="$env:POSTGRES_PASSWORD" `
  -p 127.0.0.1:5433:5432 `
  -v kloudkart_pgdata:/var/lib/postgresql `
  postgres:18 `
  -c max_connections=500
```

This creates:
- A PostgreSQL 18 container named `kloudkart-postgres`.
- A database named `kloudkart`.
- A database user named `kloudkart_user`.
- A local connection on port `5433`.
- A persistent Docker volume named `kloudkart_pgdata`.

Wait for the database to become ready:

```powershell
docker exec kloudkart-postgres pg_isready
```

Expected output:

```text
/var/run/postgresql:5432 - accepting connections
```

**Important:** If a container or volume with these names already exists, inspect it before proceeding. Do not remove existing containers or volumes blindly.

```powershell
docker ps -a --filter "name=kloudkart-postgres"
docker volume ls --filter "name=kloudkart_pgdata"
```

### 5. Copy SQL scripts and source data into the container

The supplied `load.sql` uses PostgreSQL client-side `\copy` commands. The CSV files must therefore be accessible to the `psql` client.

Create a working directory inside the container:

```powershell
docker exec kloudkart-postgres mkdir -p /tmp/kloudkart
```

Copy the project resources and SQL scripts:

```powershell
docker cp .\M03_Resources kloudkart-postgres:/tmp/kloudkart/
docker cp .\sql kloudkart-postgres:/tmp/kloudkart/
```

The container will then contain the SQL scripts and source data under:

```text
/tmp/kloudkart/M03_Resources/
/tmp/kloudkart/sql/
```

### 6. Create the source tables

**Warning: `schema.sql` is destructive.** It drops and recreates the six source tables. Only execute it against a new or intentionally reset project database.

Run:

```powershell
docker exec -w /tmp/kloudkart/M03_Resources kloudkart-postgres `
  psql -U kloudkart_user -d kloudkart `
  -v ON_ERROR_STOP=1 -f schema.sql
```

The command stops if an SQL error occurs.

### 7. Load the source data

Run:

```powershell
docker exec -w /tmp/kloudkart/M03_Resources kloudkart-postgres `
  psql -U kloudkart_user -d kloudkart `
  -v ON_ERROR_STOP=1 -f load.sql
```

The loading script imports the six CSV extracts, analyses the tables and displays their row counts.

Confirm that the counts match the expected source counts documented in the Data Quality Findings section.

### 8. Execute all eight project stages

From the project root, run:

```powershell
docker exec -w /tmp/kloudkart/sql kloudkart-postgres `
  psql -U kloudkart_user -d kloudkart `
  -v ON_ERROR_STOP=1 -f run_all.sql
```

The orchestration file executes the eight stages in the intended order:

| Stage | Purpose |
|---|---|
| 01 | Verify source tables, row counts and inspect the database |
| 02 | Diagnose source-data quality issues |
| 03 | Implement atomic stock reservation |
| 04 | Build the customer spending report |
| 05 | Build the recursive category low-stock rollup |
| 06 | Measure query performance |
| 07 | Implement inventory movement auditing |
| 08 | Produce the final SQL write-up |

The orchestration file uses relative `\ir` paths to locate the stage scripts. Copying the complete `sql` directory preserves those paths.

It does not execute `schema.sql` or reload the source CSV files.

### 9. Configure the Python database connection

The supplied concurrency test reads the connection string from the `DATABASE_URL` environment variable.

Set the connection string in the current PowerShell session:

```powershell
$encodedPassword = [uri]::EscapeDataString($env:POSTGRES_PASSWORD)

$env:DATABASE_URL = "postgresql://kloudkart_user:$encodedPassword@localhost:5433/kloudkart"
```

This allows Python to connect to the PostgreSQL container through the mapped local port.

### 10. Run the concurrency validation

With the virtual environment activated, run:

```powershell
python .\M03_Resources\race_test.py
```

The supplied test checks:
- Repeated two-buyer races for the last available unit.
- Four hundred concurrent purchase attempts against fifty units.
- Rejection of an order exceeding available stock.
- Preservation of inventory movement records after successful purchases.

The test creates its own temporary product fixtures and removes them after execution.

**The supplied `race_test.py` must remain unchanged.**

### Database Configuration Reference

| Setting | Value |
|---|---|
| Docker image | `postgres:18` |
| PostgreSQL version used for validation | `18.7` |
| Container name | `kloudkart-postgres` |
| Database | `kloudkart` |
| Database user | `kloudkart_user` |
| Host | `localhost` |
| Host port | `5433` |
| Container port | `5432` |
| Persistent volume | `kloudkart_pgdata` |
| Session connection limit | `500` |

The database password is configured locally and must never be committed to Git.

### Safe Rerun Guidance

| File or operation | Guidance |
|---|---|
| `schema.sql` | Destructive. Only run against a fresh or intentionally reset database. |
| `load.sql` | Imports source data. Run once after creating the source tables; do not load the same extracts repeatedly. |
| `sql/run_all.sql` | Executes the eight project stages. Review individual stages before rerunning against an existing database because some stages create or replace database objects. |
| `race_test.py` | Runs concurrency validation using `DATABASE_URL`. |
| Docker volume | Persists database files beyond container restarts. Removing it can destroy the database. |

For an existing populated project database, do not repeat the fresh-database preparation steps. In particular, never run `schema.sql` or `load.sql` simply to rerun an analysis.

## Data Quality Findings

The supplied dataset contains six source tables with the following verified row counts:

| Table | Rows |
|---|---:|
| Categories | 94 |
| Products | 4,023 |
| Customers | 40,420 |
| Orders | 159,384 |
| Order items | 336,559 |
| Inventory log | 282,352 |
| **Total** | **822,832** |

The diagnosis identified several issues relevant to operational and reporting reliability:

- 14 products had negative stock quantities.
- 577 products had zero stock.
- 1,094 products had stock between one and five units.
- 692 order-item records referenced missing orders.
- 148 order-item records had missing unit prices, affecting 147 orders.
- 155 qualifying orders referenced missing customer records, representing 146 distinct missing customer IDs.
- The category hierarchy contained a missing parent reference and a circular relationship.
- 120 historical inventory-log records referenced products that were no longer present in the products table.

These findings are documented in `docs/data_findings.md` and supported by the SQL evidence files.

## Validation and Results

### Concurrency and Stock Reservation

The supplied `M03_Resources/race_test.py` was used unchanged.

All four supplied tests passed:

- In 25 repeated last-unit races, exactly one buyer succeeded each time.
- In 400 concurrent purchase attempts against 50 available units, 50 purchases succeeded and 350 were refused.
- An order requesting more units than available was rejected without reducing stock.
- In a 12-buyer race for five units, five purchases succeeded and five inventory movements were recorded.

The 400-attempt test completed in approximately 6.47 seconds in the recorded environment.
It completed in approximately 3.97 seconds during a later independent rerun. The difference is environment-dependent and does not change the pass result.

See `evidence/04_concurrency_and_audit_validation.md`.

### Customer Spending Report

The report returned all 40,420 customers and included the required 12 monthly values and running monthly totals for each customer.

The report contained 124,199 qualifying orders. A total of 1,838 customers had no qualifying spending.

The business reconciliation identified:

- Source qualifying order total: 380,566,270.90
- Attributed customer report total: 380,138,602.03
- Unattributed qualifying order value: 427,668.87
- Remaining unreconciled difference: 0.00

The separate unattributed-orders view accounts for the difference without silently excluding those orders from the reconciliation.

### Category Rollup

The category report returned 95 rows: 94 category rows and one unassigned-products row.

It identified 1,685 low-stock products, including:
- 14 with negative stock.
- 577 with zero stock.

The measured category rollup execution time was approximately 38.7 milliseconds in the recorded environment.

### Performance Measurement

The customer report was benchmarked using `EXPLAIN ANALYZE` and buffer statistics.

In the recorded paired measurements:

| Configuration | Execution time |
|---|---:|
| Default settings | 5,767.862 ms |
| Session-tuned settings | 3,882.653 ms |

The tuned run used session-level settings:

```sql
SET jit = off;
SET work_mem = '64MB';
```

Both runs returned 40,420 rows. The tuned run was approximately 32.7% faster in that paired measurement and avoided temporary-file reads and writes.

These are measurements from the development environment, not guaranteed production service levels. See `docs/performance_measurement.md` for methodology and limitations.

## Architecture Decisions

The main architectural decisions are documented in `docs/adr/`:

- **ADR-001:** Atomic stock reservation and overselling prevention.
- **ADR-002:** Customer spending report design.
- **ADR-003:** Category hierarchy rollup.
- **ADR-004:** Inventory audit trail.

Each record describes its context, decision drivers, alternatives, implementation, consequences, validation evidence and future considerations.

## Additional Improvement Beyond the Brief

The project implements a separate `monday_report_unattributed_orders` view.

This makes qualifying orders with missing customer records visible and allows the customer spending report to reconcile exactly with the qualifying source order total.

The improvement is explained in `docs/improvement_beyond_brief.md`.

## Limitations and Assumptions

The solution improves database-level correctness and reporting but does not resolve every source-data or operational issue.

Important limitations include:

- The low-stock threshold of five units is an implemented reporting assumption, not a confirmed management policy.
- Qualifying order statuses are explicitly defined in the reporting logic and may require business confirmation.
- The source database contains historical orphan records and missing values. The solution identifies these issues rather than fabricating missing source data.
- `SESSION_USER` identifies the PostgreSQL session user, not necessarily the real employee operating a business application.
- The audit table is not made immutable by this implementation; stronger access controls and retention policies may be required.
- Performance results depend on the environment, data distribution, cache state and concurrent workload.
- The reporting window is anchored to the latest order month in the dataset. The source contains future-dated records, so the reporting anchor should be reviewed before operational use.

## Supporting Documentation

| Document | Purpose |
|---|---|
| `docs/data_findings.md` | Source-data diagnosis and business implications |
| `docs/client_memo.md` | Management-facing summary and recommendations |
| `docs/performance_measurement.md` | Benchmark methodology and measured results |
| `docs/improvement_beyond_brief.md` | Unattributed-order reconciliation improvement |
| `docs/adr/` | Architecture decisions and their validation |
| `evidence/` | Reproducible SQL evidence and concurrency results |

## Project Scope

This is a database-focused engineering solution built around the existing PostgreSQL environment. It does not introduce a separate data warehouse, message broker, application server or additional infrastructure.

The implementation prioritises transactional correctness, transparent reporting, traceable inventory movements and measurable performance within the existing system constraints.
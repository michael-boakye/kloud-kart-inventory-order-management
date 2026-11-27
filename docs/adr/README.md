# Architecture Decision Records (ADRs)

## Purpose

This directory contains the Architecture Decision Records for the Kloud Kart Inventory and Order Management project.

An ADR documents an important technical or architectural decision, the problem that required it, the alternatives considered, the selected approach, its consequences, and the evidence used to validate it.

These records provide a traceable explanation of why the solution was designed and implemented in its current form. They also help future developers understand existing design choices before modifying the system.

## Recorded Decisions

| ADR | Decision | Main concern |
|---|---|---|
| ADR-001 | Atomic Stock Reservation and Overselling Prevention | Preventing overselling when multiple customers attempt to purchase the same limited stock |
| ADR-002 | Customer Spending Report | Producing a complete customer spending report with lifetime totals, trailing 12-month spending, running totals and customer rankings |
| ADR-003 | Category Hierarchy Rollup | Reporting low stock across a hierarchical category structure while handling missing parents and circular relationships |
| ADR-004 | Inventory Audit Trail | Recording stock changes, their reasons, before-and-after quantities, transaction information and related orders |

## ADR Status

Each decision record contains its own status. The status indicates whether the decision is proposed, accepted, or superseded.

A decision should not be treated as approved business policy merely because it has been implemented technically. Any assumptions requiring management approval should be identified in the relevant ADR.

## How to Read the Records

The ADRs are numbered in the order in which the decisions were documented.

- **ADR-001** explains the database-level approach to atomic stock reservation.
- **ADR-002** explains the customer spending report design, reporting rules and performance considerations.
- **ADR-003** explains recursive category reporting and the treatment of problematic category relationships.
- **ADR-004** explains the stock audit mechanism and how it works with stock adjustments and order placement.

The implementation details in each record refer to the corresponding SQL scripts under `sql/stages/`, while validation evidence is documented under `evidence/`.

## Creating a New ADR

Use [`template.md`](template.md) when recording a new architectural decision.

New records should:

1. Receive the next available ADR number.
2. Use a short, descriptive filename, for example `ADR-005-short-decision-title.md`.
3. Explain the actual problem and relevant business requirements.
4. Compare realistic alternatives rather than listing options without analysis.
5. Describe the implemented approach accurately.
6. Include relevant test results, measurements or evidence references.
7. Record unresolved limitations and future considerations.

ADRs should be updated when a decision is materially changed. Where a decision is replaced, preserve the original record and mark it as superseded, referencing the replacement ADR where applicable.
# ADR-NNN — Decision Title

## 1. Status

**Status:** Proposed / Accepted / Superseded

**Date:** YYYY-MM-DD

**Related ADRs:** ADR-NNN, if applicable

## 2. Context

Describe the business or technical problem that requires a decision.

Explain:
- The existing situation.
- The specific problem or requirement.
- Why the problem matters to the system or its users.
- Relevant constraints, assumptions and existing system behaviour.

Use actual project facts wherever possible.

## 3. Decision Drivers

List and explain the main factors influencing the decision.

Examples include:
- Data integrity and correctness.
- Concurrency and transaction safety.
- Query performance.
- Maintainability.
- Compatibility with the existing database.
- Operational simplicity.
- Business reporting requirements.

Only include drivers relevant to the decision.

## 4. Options Considered

Describe the realistic approaches considered.

For each option, explain:
- How it would work.
- Its advantages.
- Its disadvantages or risks.
- Why it was accepted or rejected.

Avoid presenting alternatives as a list without explaining the trade-offs.

## 5. Architectural Decision

State the selected approach clearly.

Explain why it is the most appropriate option given the decision drivers and project constraints.

Distinguish between implemented technical behaviour and assumptions that still require business approval.

## 6. Implementation Details

Describe how the decision is implemented in the actual project.

Where applicable, include:
- Relevant SQL files, functions, views, triggers or tables.
- Important database operations and transaction behaviour.
- Business rules and validation logic.
- Error handling.
- Important implementation details that another developer needs to understand.

Reference actual project paths and object names. Do not describe functionality that has not been implemented.

## 7. Consequences and Trade-offs

Explain the effects of the decision.

Include:
- Benefits achieved.
- Technical or operational costs.
- Limitations and risks that remain.
- Effects on existing data or application behaviour.
- Any assumptions or policies requiring further confirmation.

## 8. Validation and Evidence

Identify how the decision was tested or evaluated.

Include relevant:
- Test cases and outcomes.
- Query results.
- Performance measurements.
- Data-quality findings.
- Evidence files and implementation references.

Distinguish between tests actually executed and tests merely proposed.

## 9. Future Considerations

Record improvements or unresolved issues that may require attention later.

Explain why each item matters and, where possible, what would trigger the need to address it.

Do not present future work as already completed.

## 10. Final Decision

Summarise the selected approach in a concise paragraph.

State whether the decision is accepted, proposed or superseded, and identify any important conditions or unresolved business approvals.
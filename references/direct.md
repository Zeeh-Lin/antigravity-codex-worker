# DIRECT

1. Follow the Stage 0 pre-read budget. Use the initial short status to record staged and dirty paths. If directory aggregation or quoting obscures ownership, keep commits blocked until the original baseline is established. Do not investigate implementation. Supply known entry points, allowed and forbidden paths, observable acceptance and a narrow check in [direct-task](../resources/direct-task.md).
2. Dispatch once. Read the receipt, matching summary, complete changed-path set and key patch hunks. Compare against the requested behavior. A truncated stat cannot establish scope.
3. Run a seconds-scale independent targeted check on the final files, using a project or pre-agreed command. For prose or comments alone, read the entire diff. Escalate if cheap verification cannot establish correctness. Apply [acceptance](acceptance.md).

## Failure handling

- **Routing/design** — On `STATUS: NEEDS_ARCHITECT` or new risk, stop DIRECT immediately, even on exit 0. Record any partial changes. Carry the root ID, original baseline, explored paths, open decision, failed commands and cumulative patches into [ARCHITECT](architect.md). No blind retry.
- **Implementation** — Send concrete failing evidence to the bound coding session once. Recheck the cumulative result. If unresolved, escalate as above.
- **Environment/CLI** — Check residuals and reconcile ownership before recovery. Fix the execution issue or report the blocker. Do not charge an implementation retry or escalate solely for an outage.

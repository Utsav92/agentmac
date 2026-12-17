# Agent design

`intent → plan → validate → (approve → execute → verify)* → report`

1. **Intent.** `IntentClassifier` separates questions, document work, screen questions and actions.
2. **Plan.** `TaskPlanner` uses deterministic templates for known jobs and asks the model for a JSON draft otherwise.
3. **Validate.** `PlanValidator` rejects unknown tools, bad arguments, dependency cycles and dangling references before anything runs.
4. **Execute.** `ExecutionEngine` runs steps with timeouts, a pause gate, cancellation, a resource coordinator that refuses overlapping writers, and checkpoints.
5. **Approve.** Steps at risk level 2 or 3 pause for the user. The approval token is bound to a SHA-256 digest of the exact tool call, is single-use and expires.
6. **Verify.** Tools check their own postconditions (file exists, hash matches, field contains the text). A step is not reported as done unless its check passes.
7. **Recover.** Batch moves roll back on partial failure. File operations are journaled for undo, which skips anything changed since. A failed or interrupted task can be resumed from Activity: finished steps are skipped, remaining changes ask for approval again, and a task whose changes were undone cannot be resumed.

Task states and legal transitions live in `Agent/AgentStateMachine.swift`. Emergency stop cancels the task, rejects any open approval and stops speech.

# Workflows

A workflow is a Codable DAG of tool nodes (`Automation/Workflows/WorkflowDefinition.swift`). Each node has a tool id, arguments, dependencies, a retry count and a continue-on-error flag. Workflows compile to the same `AgentPlan` as chat requests, so validation, scope checks and approvals are identical. Saving a workflow does not pre-approve anything.

Built-in templates:

- **Research Assistant**: read and summarize authorized documents, save a report.
- **Downloads Organizer**: classify a folder, preview, approve, move, verify.
- **Screenshot to Report**: OCR a capture and write it up as Markdown.

Edit and run them from **Workflows** in the sidebar.

# Tools

Risk: **0** informational, **1** scoped read, **2** reversible change (approval), **3** sensitive change (approval). There is no shell, script or code-execution tool.

| Tool | Risk | Effect |
|---|---|---|
| `listAuthorizedFiles` | 1 | List an authorized folder |
| `searchIndexedFiles` | 1 | Hybrid search over authorized, indexed files |
| `findRelevantDocuments` | 1 | Answer from indexed documents, with citations |
| `getFileMetadata` | 1 | Size, type, dates |
| `readSelectedDocument` | 1 | Extract text from authorized documents |
| `analyzeImage` | 1 | OCR, plus a local vision model if installed |
| `extractScreenshotText` | 1 | OCR a capture or authorized image |
| `getSelectedWindow` | 1 | Describe the user-selected capture |
| `captureSelectedWindow` | 1 | Use the capture picked in the system picker; cannot start one |
| `classifyDocuments` | 1 | Propose an organization; changes nothing |
| `verifyResult` | 1 | Check that paths exist |
| `generatePlan` | 0 | Draft a plan without running it |
| `previewFileChanges` | 0 | Render proposed moves |
| `cancelWorkflow` | 0 | Stop the running plan |
| `createFolder` | 2 | New folder, undoable |
| `copyFile`, `moveFile` | 2 | Never overwrites, undoable |
| `renameFile` | 2 | Keeps the extension, undoable |
| `moveApprovedFiles` | 2 | Batch move, all-or-nothing, undoable |
| `createTextDocument`, `createMarkdownReport`, `exportCSV`, `exportJSON` | 2 | New file only, undoable |
| `saveWorkflow` | 2 | Save a workflow definition |
| `requestUserApproval` | 2 | Explicit checkpoint; grants nothing to other steps |
| `undoSupportedAction` | 2 | Reverse an earlier task's file operations |
| `openApplication`, `activateApplication`, `openAuthorizedFile` | 2 | Launch or activate any app that is not blocked; open an attached or picked file |
| `moveToTrash` | 3 | Trash, never permanent deletion, undoable |
| `activateApprovedControl` | 3 | Press one named control via Accessibility |
| `setApprovedTextField` | 3 | Set one non-secure text field via Accessibility |
| `invokeSupportedAppIntent` | 3 | Ask Shortcuts to run a named shortcut; its outcome cannot be verified |

To add a tool: define its `ToolSpec` (inputs, capabilities, risk, timeout) and body, register it in `Tools/ToolRegistry.swift`, and add tests for the refused paths as well as the happy path.

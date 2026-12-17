# Security

## Threats considered

| Threat | Mitigation |
|---|---|
| Prompt injection in documents, OCR text or UI text | Content is wrapped as untrusted data; more importantly, effects require a validated tool call inside the task's scope plus user approval at risk ≥ 2 |
| Path escape (`..`, symlinks, dangling links) | realpath canonicalization, dangling-link refusal, protected system and credential roots |
| Approval reuse or swap (approve A, run B) | Token bound to SHA-256 of the exact call, single use, short TTL |
| Silent data loss | No overwrite, no permanent delete, journaled undo, rollback on partial batch failure |
| Credential exposure | Secure fields excluded from Accessibility snapshots; memory rejects secret-looking text and is encrypted with AES-GCM, key in Keychain |
| Malicious model files | Pinned revisions, hash verification, data-file allow-list, no remote code |
| Runaway agent | Step timeouts, cancellation, emergency stop |

Tests for these are in `AgentMacTests/SafetyTests.swift` and `AcceptanceTests.swift`.

## Limits of these claims

- No independent security review or penetration test has been done.
- Injection defenses reduce risk; they cannot make a language model immune. **Read the approval dialog**: it is the real boundary.
- The app is not sandboxed. Scope checks are enforced by AgentMac's code, not by the OS.
- A shortcut run through `invokeSupportedAppIntent` does whatever that shortcut does, outside AgentMac's scope checks.

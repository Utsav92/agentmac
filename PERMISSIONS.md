# Permissions

Two independent layers. Both must allow an action.

**macOS (TCC)** — requested only when the feature is first used:

| Permission | Needed for | Without it |
|---|---|---|
| Screen Recording / system picker | Capturing a window or display | Open or attach a screenshot file |
| Accessibility | Reading or pressing controls in other apps | Everything else works |
| Microphone + Speech Recognition | Push-to-talk | Type instead |

**AgentMac** — files and folders you attach or grant, apps you authorize for reading or controlling their interface (just launching an app needs only the per-action approval), and a per-action approval for every risk 2–3 step. Grants can be revoked in Settings; revoking a folder also removes its search index entries and derived memory.

AgentMac does not click permission dialogs, authentication prompts or system consent controls, and does not read secure text fields. Those are handed back to you.

The only entitlement requested is audio input. Hardened runtime is on. App Sandbox is off (see DISTRIBUTION.md).

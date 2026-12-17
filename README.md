# AgentMac

**Your Mac. Your intelligence.** A local-first AI desktop agent for macOS 26+ on Apple Silicon: cited document answers, screenshot understanding, approval-gated file organization, reusable workflows and on-device voice input.

## Demo video

[Watch the 5-minute demo of all features](docs/AgentMac-demo.mp4)

## Quick start

```bash
Scripts/demo.sh         # build and launch with isolated data + synthetic sample files
Scripts/test.sh         # unit, safety, integration and acceptance tests
Scripts/benchmark.sh    # measure on your Mac -> Benchmarks/results.md
open AgentMac.xcodeproj # or work in Xcode, scheme "AgentMac"
```

Needs Xcode 26+ (developed on Xcode 27.3, macOS 27.0, M5 Pro). The default model is Apple's on-device Foundation Model, so no download is needed when Apple Intelligence is enabled.

## Try it (demo mode)

Sample files are in `.build/demo/files`.

1. Attach the three PDFs in `Papers/`, ask **"Summarize these three PDF documents"**.
2. Attach `Downloads/screenshot_001.png`, ask **"What does this error message mean?"**
3. Attach the `Downloads/` folder, ask **"Organize this folder"**. Review the moves, allow, then undo from Activity.

## What has been verified

See [PROGRESS.md](PROGRESS.md). Features that need a macOS privacy grant (screen capture, Accessibility control, microphone) are implemented but have **not** been exercised end to end yet.

## Documentation

[Setup](SETUP.md) · [Architecture](ARCHITECTURE.md) · [Agent design](AGENT_DESIGN.md) · [Tools](TOOLS.md) · [Workflows](WORKFLOWS.md) · [Models](MODELS.md) · [Model compatibility](MODEL_COMPATIBILITY.md) · [Permissions](PERMISSIONS.md) · [Security](SECURITY.md) · [Privacy](PRIVACY.md) · [Database](DATABASE.md) · [Testing](TESTING.md) · [Benchmarks](BENCHMARKS.md) · [Distribution](DISTRIBUTION.md) · [Roadmap](ROADMAP.md) · [Progress](PROGRESS.md)

## Skydive

Talk (or type) a task and AgentMac works your apps step by step. Start it with `⌃⌥S`, the airplane button next to the message box, or the menu bar. Press `Esc` twice to stop.

- Needs Accessibility permission, and works best with the Qwen3 4B model. Full access (on by default) lets it use any app that isn't blocked; turn it off to limit it to Settings → Automation → Authorized applications.
- It can also use menu bar commands and split the screen between 2–4 apps.
- Opening, clicking and typing run without asking. AgentMac asks before sending, deleting or buying, and before any control it cannot identify. Settings → Automation → Skydive → *Ask before every step* restores full prompting.
- The rules are enforced in `Automation/Skydive/SkydivePolicy.swift`, not by the model. Label matching is a heuristic and is tuned for English interfaces.
- Terminal, System Settings and Passwords are never driven. Script Editor, Automator, Shortcuts and IDEs can be opened but not clicked or typed into.

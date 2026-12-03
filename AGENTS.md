# Agent Instructions

This file is durable context for coding agents working on Homestead. Keep it short, practical, and current.

## Project Shape

Homestead is a native SwiftUI iOS frontend for Home Assistant. Home Assistant owns backend logic, integrations, devices, entities, automations, scenes, scripts, and service execution. Homestead should stay a focused native UI.

Use Home Assistant's expected API shape whenever possible. The app is WebSocket-first for core state, events, registries, and service calls. Do not add REST, mobile-app/webhook, or custom URL paths unless a specific Home Assistant feature is officially exposed that way.

For product direction, existing feature inventory, likely next work, and intentionally deferred ideas, read `Docs/PRODUCT_ROADMAP.md`.

For tactical handoff, definition of done, token budget guidance, fresh-chat handoffs, reasoning-level defaults, UI verification expectations, and major decision records, read `Docs/NEXT_STEPS.md`, `Docs/DEVELOPMENT_WORKFLOW.md`, and `Docs/ADR/README.md`.

## Important Architecture

- `HAWebSocketClient` owns socket transport, authentication, request/response routing, state snapshots, event subscription, and service calls.
- `HomeAssistantService` is the UI-facing controller for connection state and user intents.
- `HAStateStore` is the single source of truth for entity state.
- DTOs in `Core/HomeAssistant` should not be read directly by SwiftUI views.
- `EntityMapper` converts Home Assistant DTOs into domain models.
- Dashboard cards should observe per-entity state through `HAEntityState` where possible to avoid broad store invalidation.
- Live Home Assistant updates are batched before touching SwiftUI state. Preserve that unless profiling proves it is unnecessary.
- Use documented Home Assistant APIs in their intended roles: WebSocket for the main data/control plane, HTTP for documented media or auth surfaces, and native-app/mobile-app registration only for companion-app capabilities that require it.

## Dashboard Schema Upgrades

Dashboard persistence uses the ordered migration and recovery pipeline in `DashboardConfigurationMigration.swift`. Do not use a schema-version bump to reset saved dashboards.

- Before increasing `DashboardConfigurationDocument.currentSchemaVersion`, add an explicit migration from the immediately preceding version and retain every older supported step so documents can migrate sequentially across multiple releases.
- Keep local, profile-scoped, Canvas preview, and iCloud dashboard payloads on the same migration path. Do not add a one-off decoder or reset behavior for only one storage surface.
- Preserve dashboard and item IDs, ordering, names, display titles, setup state, supported items, and selected-dashboard state unless the product change explicitly makes a field impossible to retain.
- Let the existing lossy collection decoding remove only malformed or unsupported cards or dashboards. Preserve last-known-good backups, rejected-payload quarantine, and newer-schema write protection.
- Treat a document created by a newer app schema as read-only data: never replace it with an empty or default dashboard and never advance the iCloud dashboard timestamp when its payload was rejected.
- Add focused tests for the new migration step, chained migration where applicable, selection preservation, malformed-item isolation, backup recovery, newer-schema non-overwrite behavior, profile bundles, and iCloud decoding/application.
- Update `Docs/NEXT_STEPS.md` and `Docs/DEVELOPMENT_LOG.md` when a schema version or migration contract changes.

## Swift Code Organization

Use comments for structure and intent, not noise.

Prefer `// MARK:` sections in non-trivial Swift files to make navigation easier in Xcode and future reviews. Exact section names can vary by file, but keep them clear and consistent.

- SwiftUI views usually follow `// MARK: - Properties`, `// MARK: - Body`, `// MARK: - Sections`, `// MARK: - Actions`, then `// MARK: - Helpers`.
- Services and managers usually follow `// MARK: - Properties`, `// MARK: - Lifecycle`, `// MARK: - Public API`, `// MARK: - State / Routing`, then `// MARK: - Private Helpers`.
- Models, mappers, and resolvers usually follow `// MARK: - Initialization`, `// MARK: - Public API`, `// MARK: - Mapping`, then `// MARK: - Helpers`.

Add brief comments only for non-obvious architecture decisions, important product/UX behavior, platform/API limitations, intentional tradeoffs, or migration/backward-compatibility logic. Avoid comments that simply restate obvious code.

## UI Direction

Aim for a polished native iOS feel inspired by Apple Home:

- Soft grouped surfaces
- Large comfortable touch targets
- Minimal chrome
- SF Symbols
- Clear typography hierarchy
- Smooth interactions
- Prefer user-facing product surfaces over development or explanation surfaces. Avoid visible labels, helper text, badges, or descriptions that explain implementation details, layout mechanics, API capabilities, or why a control exists unless the user needs that information to decide.
- When a visual preview, familiar control, or direct manipulation communicates the choice, prefer that over explanatory copy. Dashboard customization should feel like choosing and arranging Home controls, not configuring schema.

Be careful with `.regularMaterial`, `.thinMaterial`, large shadows, and implicit animations inside scrolling grids. These caused real dashboard lag with live Home Assistant data.

## Credentials

Do not commit Home Assistant URLs, tokens, personal Xcode schemes, or generated user data. Live preview setup is documented in `Docs/PREVIEW_CREDENTIALS.md`.

## Useful Commands

Codex desktop is the primary agentic development surface for this repository. When the Build iOS Apps tooling is available, prefer XcodeBuildMCP for simulator discovery, session defaults, build/run, screenshots, and UI inspection; keep the shell commands below as reliable fallbacks. Visible UI work should use the deterministic preview routes or isolated live preview plus the in-app simulator mirror described in `Docs/DEVELOPMENT_WORKFLOW.md` and `Docs/PREVIEW_CREDENTIALS.md`. Do not require VS Code or another editor to be open.

```sh
xcodebuild -project Homestead.xcodeproj -scheme Homestead -destination 'generic/platform=iOS Simulator' build
xcodebuild -project Homestead.xcodeproj -scheme Homestead -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5' -only-testing:HomesteadTests test
```

If the named simulator is unavailable, inspect local simulators and choose an installed iPhone runtime.

Prefer focused tests over broad simulator test suites unless the change truly needs a broad run. After any `xcodebuild test`, run `Scripts/xcode_storage_hygiene.sh`. It reports Xcode storage and, with the user's standing approval, automatically clears only `~/Library/Developer/XCTestDevices/*` when it exceeds 5 GB and no test process is active. Report any cleanup in the summary. Never automatically clear DerivedData or normal Simulator data.

For repeatable physical-device performance profiling, use `Docs/PERFORMANCE_PROFILING.md`.

Use the repo-owned `homestead-ios-verify` skill for code, test, documentation, and visible UI completion checks. It selects the proportional build, focused-test, simulator/browser, storage-hygiene, and diff-review path automatically.

## Delegation And Final Review

- Codex may delegate substantial independent read-heavy work without a separate user request when parallel exploration, source tracing, test-gap analysis, log inspection, or final review materially improves quality or latency.
- Keep delegation bounded to one or two workers for ordinary Homestead work. Keep agent nesting at one level.
- Keep production code edits single-owner by default. Do not run competing Xcode builds, tests, or simulator mirrors against the same destination.
- Do not delegate tightly coupled one-file work or documentation-only changes when coordination would cost more than it saves.
- Before committing a substantial multi-file change, perform a read-only final review for correctness, regressions, official Home Assistant contract compliance, SwiftUI state ownership, missing tests, visual verification gaps, and unrelated diffs. Resolve actionable findings or report why they remain.

## Release Notes

- For each tester-visible iOS change, update `TestFlight/WhatToTest.en-US.txt` in the same change. Use short tester-facing lines that start with a literal `•` and a space. Add explicit testing instructions only when an important check would otherwise be easy to miss. Compare against the newest confirmed TestFlight build's source and retain other changes still pending for that build.
- Xcode Cloud reads this file when distributing the build to TestFlight. For an authorized upload outside Xcode Cloud, use the same text in that exact build's What to Test field in App Store Connect. Verify it was saved before calling notes published. Record the actual uploaded build and source in release history.

- When providing TestFlight or App Store update notes, put the pasteable user-facing copy in a fenced plain-text code block so the user can copy it directly instead of extracting it from rendered Markdown.
- Log uploaded builds in `Docs/releases/ReleaseHistory.md` using the latest entry as the published-build boundary.

## Git Hygiene

- In Codex Cloud or any workspace without Xcode, use the hosted **Homestead iOS verification** workflow for authorized iOS changes. After reviewing the diff and running available checks, commit on a task branch, push it, and open a PR to run the hosted check. Wait for the relevant checks and review the rendered evidence for UI changes before merging. If the workflow does not exercise the changed screen, obtain focused simulator evidence. See `.agents/skills/homestead-ios-verify/SKILL.md` for the hosted path.

- Preserve user-made asset changes unless explicitly asked to modify them.
- Do not revert unrelated work.
- Keep commits focused.
- After completing a self-contained requested change, default to committing it once relevant verification passes, unless the user asks not to commit, the work is exploratory or unfinished, verification fails, or unrelated user changes would make a focused commit unsafe.
- If a completed change is not committed, explain why and leave the worktree state clear.
- For cross-device handoffs, verify the intended branch or pull request before resuming. When publishing verified, scoped changes is authorized, push the task branch and record its published branch or pull request, verification, and next step. Flag anything that still requires the original device.
- Update `Docs/DEVELOPMENT_LOG.md` only for meaningful architecture, performance, feature, or workflow milestones.

## Current Priorities

Likely next product work is tracked in `Docs/PRODUCT_ROADMAP.md`. Keep this file short and update the roadmap when priorities or feature direction meaningfully change.

When completing roadmap/API-related work, update `Docs/PRODUCT_ROADMAP.md` and `Docs/API_CAPABILITY_INVENTORY.md` if feature status, priority, API confidence, or deferred scope changed.

When completing or changing the active workstream, update `Docs/NEXT_STEPS.md` so the next chat can resume without relying on chat history.

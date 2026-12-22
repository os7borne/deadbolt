---
status: built 2026-12-22 (builds for Mac and iOS Simulator; not installed, not run on a device); P5 Dynamic Type not done
progress:
  - "[x] P1 password step (show/hide, strength, visible passphrase, back), scrolling, path-aware progress, AutoFill fallback + refresh, Face ID copy, link-path unlock line, QR copy"
  - "[x] P2 Recovery Kit PDF + check 3 words (Core RecoveryCheck + 5 tests), Settings reminder"
  - "[x] P3 Mac step rail + Open at login / AutoFill checklist"
  - "[x] P4 You're set screen"
  - "[ ] P5 Dynamic Type"
  - "[ ] Device test matrix (below) on iPhone 11 and Mac"
  - "[ ] Owner answers to the open questions (built with the recommended defaults)"
---

# First-run onboarding (iPhone + Mac)

Scope (owner, 2026-12-22): **first run only**, iOS and macOS, written for a stranger (an invitee), not just the owner.
Not in scope: Chrome extension setup, import flow, empty-vault screen, website/invite email. "You're set" links to them.

Design canvas: https://claude.ai/artifact/SgV1KQgyN6SWshNb88u73W (flow map, iPhone x7, Mac x2). Sample words only; no real vault data in any mock.

## What exists (read from code 2026-12-22)

`Apps/Shared/Views/Onboarding.swift` (276 lines), shown by `RootView` while `state == .noVault || !session.onboardingFinished`.
Steps: welcome → password → words → biometrics → system (iOS AutoFill / Mac open at login) → `finish()` straight into the vault.
Other ways in: `JoinView` (link, `Sync/LinkViews.swift`), `RestoreView` (`Views/ImportBackupViews.swift`). Resume via `Prefs.onboardingPending` + `.task` in `OnboardingView`.

## Problems found

| # | Problem | Where | Fix |
|---|---|---|---|
| 1 | "Suggest a passphrase" fills a `SecureField`, so the person can't read the words they're told to write down; the only copy is a 60 s clipboard entry | `passwordStep` | Show/hide toggle; a suggestion switches both fields to visible |
| 2 | Copy says "Nobody can reset it", but a Face ID device or the Recovery Kit can set a new master password (AGENTS.md §4) | `passwordStep` | "We can't reset it, but your Recovery Kit can" |
| 3 | Words are never checked and there is no PDF/print in onboarding, though `RecoveryKitPDF` exists (`SettingsViews.swift` ~432) | `wordsStep` | P2 |
| 4 | Progress reads "Step 3 of 4" for linked and restored devices, which enter at Face ID | `progress` (`step.rawValue`) | Count steps on the person's own path |
| 5 | No back button; steps aren't in a `ScrollView`, so the 24-word grid or password step can clip on a small iPhone or the Mac's 540 pt minimum height (**measure before claiming**) | `body` | Back until the vault exists; scroll the content |
| 6 | If the system AutoFill prompt returns false, the only feedback is a toast | `systemStep` (iOS) | Inline "still off" card with the 3 Settings steps; refresh on `scenePhase == .active` |
| 7 | Mac onboarding never mentions AutoFill, which needs a manual switch in System Settings (AGENTS.md §7 lesson) | `systemStep` (macOS) | Two-row checklist: Open at login, AutoFill |
| 8 | Face ID copy hard-codes "14 days" and omits "after a restart" | `biometricsStep` | Build the sentence from `LockPolicy.passwordReprompt` |
| 9 | A linked device lands on the unlock screen with only a toast ("Enter your master password") | `JoinView` → `reloadAfterLink` | Unlock screen shows one line while `Prefs.joinedByLink`: "Use the master password you set on your other device" |
| 10 | Finishing drops the person into an empty list, with no summary of what is and isn't on | `finish()` | P4 |
| 11 | Every font is `.system(size:)`, so Dynamic Type does nothing | `Font.db` in `Theme.swift` | P5, onboarding only first |

## Proposed flow

See the flow map. Create path: Welcome → Master password → Recovery Kit → **Check 3 words (new)** → Face/Touch ID → AutoFill / Mac setup → **You're set (new)**.
Link path skips the Recovery Kit screens (`Prefs.joinedByLink`, as built). Restore path enters at Face ID (as built).

Step counts for the progress bar: create 5, link 3 (unlock, Face ID, system), restore 2 (Face ID, system). Compute from a `Path` enum, not `rawValue`.

## Design decisions to carry into code

- **One scaffold, two layouts.** `OnboardingScaffold(step:, path:)` draws the progress. iPhone: capsules + "Step n of N". Mac: left rail (240 pt) with the five steps, content column 440 pt. Same step views inside.
- **Password step.** `PasswordStrength.describe` (already in `LoginForm.swift`) drives a 3-segment meter. Keep the 10-character minimum; strength is advice, not a gate. Suggesting a passphrase shows it in clear in both fields and still copies it (60 s).
- **Check 3 words.** Pick 3 distinct indices of 24 (not adjacent), ask for them in order. Accept only exact wordlist matches; suggest from `Wordlist.english` as the person types. 3 wrong tries → "Show the words again". **Skippable**; skipping sets a reminder row in Settings › Recovery Kit until a check passes. Pure function `RecoveryCheck.indices(seed:)` in Core with tests; the app stores only `Prefs.recoveryChecked` (a Bool, no words, no indices).
- **Save as PDF** reuses `RecoveryKitPDF.make`; delete the temp file when the sheet closes (same as Settings).
- **You're set.** Rows: Master password, Recovery Kit (Checked / Not checked yet), Face ID, AutoFill. A row that is off is tappable and goes to its step. One primary action ("Add my first login") plus two links (Import, Link my Mac/iPhone). For restore it says how many logins came back.
- **Copy rule.** Define "master password", "Recovery Kit" once each, on the screen where they first matter. Never "vault key", "Argon2", "epoch".

## Build order

1. **P1** (no new storage): password step, scrolling, path-aware progress, back, AutoFill fallback + refresh, Face ID copy, link-path unlock line. Files: `Onboarding.swift`, `UnlockView.swift`, `Platform.swift` (`SystemSetup`).
2. **P2**: `RecoveryCheck` in Core + `Prefs.recoveryChecked`, PDF button, check screen, Settings reminder row (`SettingsViews.swift`, `MacSettingsPanes.swift`).
3. **P3**: Mac scaffold/rail. Check whether `ASSettingsHelper.openCredentialProviderAppSettings()` exists on macOS 15; if not, open `x-apple.systempreferences:com.apple.Passwords-Settings.extension` or the General › AutoFill pane and test on the Mac. Poll AutoFill state on app activation.
4. **P4**: `OnboardingDone` view; `finish()` shows it before setting `onboardingFinished`.
5. **P5**: `@ScaledMetric` sizes and `Font.system(.title…)` in onboarding; test at the largest accessibility size on the iPhone 11.

Each phase installs on the owner's devices before the next starts. Touch nothing in crypto, unlock policy or sync; this plan changes only views, copy and two Prefs bools. Per AGENTS.md §8 no SECURITY.md read is needed unless P1 item 9 changes `UnlockView` logic (it should not: copy only).

## Tests

- Core: `RecoveryCheckTests` (3 distinct indices, deterministic for a seed, never 0 or out of range, wrong/right/case/whitespace handling).
- Existing `swift test` must stay green (163).
- Resume matrix, by hand on iPhone 11 and Mac (erase Deadbolt between rows): kill after "Create vault"; kill on the words; kill on Face ID; link path then kill before unlock; restore path; deny Face ID; decline AutoFill prompt then come back from Settings; resize the Mac window to its minimum; largest Dynamic Type.
- Screenshot each step on a small iPhone size in the simulator and compare with the canvas.

## Open questions for the owner

1. **Check 3 words: required or skippable?** Recommended: skippable, with a reminder in Settings until done. (Required is safer for data but blocks a stranger who is standing in a queue.)
2. **Done-screen primary action:** "Add my first login" (recommended) or "Import passwords"?
3. **Mac layout:** step rail (recommended; the mock) or keep the single centred column?
4. **Password gating:** keep 10 characters and advice-only strength (recommended), or require "Fair" or better?
5. **Help affordance on Welcome:** a small "What's a master password / Recovery Kit?" sheet. Not drawn; say if you want it.

If these are accepted, record them in AGENTS.md §1 (one row, "First-run onboarding") and flip this plan to `in-progress`.

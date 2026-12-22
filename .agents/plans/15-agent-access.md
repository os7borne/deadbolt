---
status: proposed (nothing built; open questions at the bottom need the owner)
progress:
  - "[ ] P0 Spike: approval round trip Mac -> relay -> iPhone alert push -> Face ID -> Mac"
  - "[ ] P1 Core: agent grants, policy, approval messages, audit log (+ tests, fuzz)"
  - "[ ] P2 Mac: agent socket + local approval + Settings > Agents"
  - "[ ] P3 CLI + MCP server (find / code / fill / reveal / save / generate, `deadbolt run`)"
  - "[ ] P4 Relay alert push + iPhone approval screen + notification permission"
  - "[ ] P5 Chrome brokered fill (secret goes to the page, not into the model)"
  - "[ ] P6 Security review (SECURITY.md R19+), then remote agents (later)"
---

# Agent access ("agentic Deadbolt")

Goal (owner, 2026-12-23): **AI agents can get access to credentials, with an option to approve each access on the iPhone.**
Not in scope: an AI model inside Deadbolt (it would send vault data to a model, against the "nothing readable leaves your devices" promise).
Only the owner uses Deadbolt today, so this is built for the owner's own agents (Claude Code, browser agents, MCP clients on the Mac). No multi-user sharing.

## What exists that this builds on (read from code 2026-12-23)

- **Mac bridge** (`Apps/macOS/BridgeServer.swift`): Unix socket in the app-group container; only a process signed as `com.osborne.deadbolt.bridge` / `.safari` by this team may connect. Ops today: status, unlock, generate, items, copyItem, fillItem, accounts, fill, code, propose, save, add, site. It never returns the vault; `fill` returns one login and only if its site matches the page, with the site taken from the browser tab, not from the page.
- **One session on the Mac** (`VaultSession`): the unlocked vault, the Touch ID owner check (`OwnerCheck.swift`), auto-lock rules. Agents can only work while it is unlocked.
- **Relay**: sealed, signed device-to-device messages (`SyncMessage`: delta, snapshot, snapshotRequest, rotate). The relay already sees each message's `kind`, sender and size. It already has the iPhone's APNs token (`POST /v1/mailbox/:id/push`) and sends **silent** pushes. No visible notifications exist yet (no `UNUserNotificationCenter` code), although AGENTS.md says notifications are asked for "when device linking needs them".
- **Site matching** (`Site`, PSL-aware) and the Chrome fill cue (brass sweep + badge) are reusable.

## The problem an agent adds

An agent is software that can be tricked (a web page or document it reads can carry instructions). So the rule is: **the agent's own claims are never trusted, a human approves anything secret, and the secret goes where it's needed and nowhere else.** Three ways to give an agent a credential, safest first:

| Mode | What the agent gets | Where the secret goes | Default approval |
|---|---|---|---|
| **Fill** | "Log in to this tab" | Straight from the Mac into the page via the Chrome extension. The model never sees it | Ask each time; can be allowed for 15 min per site |
| **Run** | `deadbolt run --login github.com -- cmd` | Injected as an environment variable into that one command (like `op run`) | Ask each time |
| **Code** | The current 6-digit one-time code | Returned to the agent (expires in seconds) | Ask each time; can be allowed per site |
| **Reveal** | The password text itself | **Into the model's context, its logs and its provider.** Offered because you asked for it | **Always ask, every single time, never a standing grant**; the prompt says "this will be sent to the AI" |
| **Save / Generate** | Create or update a login (agent signed up somewhere) | Agent supplies it; or Deadbolt generates one and fills it (Fill) | Ask once per site |

Metadata (site + username of logins in the agent's allowed sites) needs no approval; passwords, codes, cards, notes and passkeys always do. Cards, identities and notes: **never** in v1.

## Design

**Identity.** Each agent is paired once in Settings › Agents (name, e.g. "Claude Code on this Mac"). Pairing creates a random token the agent's tool stores (macOS Keychain or an env var). Only a hash is kept in the vault. Revoking deletes it. Token alone is not enough: every secret needs an approval.

**Policy per agent** (synced in the vault like `generator`, per-field clocks): allowed sites (default none; matching rules same as fill), allowed modes, approval rule per mode, per-hour access limit (default 10), maximum standing-grant length (default 15 min, ceiling 1 h). Default-deny.

**Approval.** Mac creates an `ApprovalRequest` {id, agent, mode, site, the agent's stated reason (shown as untrusted text), nonce, expires in 90 s}, sealed under the vault key and signed by the Mac, sent to the iPhone through the relay as a new message kind `approval`. The relay sends a **visible push with generic text only** ("Deadbolt: approval needed"; no site, no agent). The iPhone opens the sheet: agent, site, mode, reason, [Deny] [Approve once] [Approve 15 min for this site], Face ID to confirm. Reply = a signed `approvalResponse` {id, nonce, decision, until}; the Mac verifies the iPhone's device signature and the nonce (single use). **The Mac also shows a Touch ID prompt at the same time; first answer wins.** If the iPhone is unreachable the Mac prompt still works. Setting "Require iPhone" (no Mac fallback) for people who don't trust the Mac to be unattended.

**What the approval screen must make hard to miss:** the site's registrable domain in large type, a warning if it doesn't match the page the agent says it is on, and for Reveal the line "This password will be sent to the AI."

**Audit.** Every request (allowed, denied, expired) is logged on the Mac and iPhone: time, agent, mode, site, who approved, result. No secret in the log. Viewable in Settings › Agents. Retained 90 days. "Revoke all agents" button.

**Transport for agents.** Local only in v1: a new socket `agent.sock` (0600, app-group container) speaking JSON, plus a small signed CLI `deadbolt` bundled in the app that the MCP server (stdio) wraps. Remote or cloud agents are a later phase (an agent would be a restricted "device" with its own key through the relay; same approval flow).

## Threats this has to answer (becomes SECURITY.md R19+)

| Threat | Answer |
|---|---|
| Prompt injection makes the agent ask for the bank's password on an attacker's page | Fill takes the site from the browser tab, not from the agent. Reveal/Run/Code show the domain on the approval screen; allowed-sites list blocks others by default |
| Approval fatigue (tap approve on everything) | Rate limit, standing grants capped at 1 h, Reveal never standing, request count shown, audit log |
| Stolen agent token | Token can only ask; secrets still need your Face ID. Revoke in one tap; token bound to the Mac user and the socket |
| Malicious process impersonates the agent | Socket 0600 and token hash; only paired names accepted; unknown client = alert, no prompt spam (limit unpaired attempts) |
| Replay of an old approval | Single-use nonce, 90 s expiry, bound to request id, agent, site and mode |
| Relay compromise | Sees one more message kind and timing; payload sealed and signed. Push text is generic |
| Secret leaks via agent logs/provider | Fill and Run keep it out of the model. Reveal says so, per access. No secret ever written to the audit log |
| Vault locked / device lost | Agents get nothing while locked; removing a device revokes its approvals (existing key rotation) |

## Phases

- **P0 (spike, 1 session):** prove the loop on real devices before building policy: Mac sends a sealed test `approval` through the relay, relay sends a visible push, iPhone shows a Face ID sheet, signed reply returns to the Mac. Measure latency and what happens when the app is killed or Low Power Mode is on. Decide whether visible pushes need an APNs `alert` type path in the relay (likely yes) and the notification permission moment (Settings › Agents, when the first agent is paired; not during onboarding).
- **P1 Core:** `AgentGrant`, `AgentPolicy`, `ApprovalRequest/Response`, `AuditEntry` in `DeadboltCore`, sealed + signed + versioned like `SyncMessage`; unit tests for expiry, replay, wrong signer, wrong site; add to `FuzzTests`.
- **P2 Mac:** `AgentServer` next to `BridgeServer`, Touch ID approval sheet, Settings › Agents (pair, rules, log, revoke all).
- **P3 CLI + MCP:** tools `find_login(site)`, `get_code(site)`, `fill_login()` (current tab), `run_with_login`, `reveal_password`, `save_login`, `generate_password`. Registers with `claude mcp add`.
- **P4 Relay + iPhone:** `approval` kind in the relay (still ciphertext), alert push, iOS approval screen, Settings › Agents (log, revoke).
- **P5 Chrome:** `agentFill` op: the Mac tells the extension which tab to fill; extension fills with the existing cue plus an "agent" badge; site from `sender.tab.url`.
- **P6:** review + SECURITY.md, privacy page (relay now also sees approval messages and timing, "what the relay can see" list), recovery drill addition ("revoke all agents"). Remote agents only after this.

Each phase installs on the owner's devices and is tried before the next starts. Read SECURITY.md before every phase (crypto, bridge, sync, AutoFill extension are all touched).

## Open questions for the owner

1. **Reveal at all?** You asked for agents to "get" credentials, so the plan includes Reveal, but it puts passwords into a model's context. Recommended: keep it, always per-access approval, never standing. Alternative: Fill/Run/Code only.
2. **Approve on Mac and iPhone at once, first wins (recommended), or iPhone only?**
3. **Standing grants:** allow "approve for 15 min on this site" (ceiling 1 h)? Recommended yes, for Fill and Code only.
4. **Local agents on the Mac only for v1** (recommended), remote/cloud agents later?
5. **Visible notifications on the iPhone** (new permission prompt, generic text). OK?
6. **Which agents first?** Assumed Claude Code on the Mac (MCP/CLI) and a browser agent driving Chrome with the Deadbolt extension.

If these are accepted, record them in AGENTS.md §1 ("Agent access") and start P0.

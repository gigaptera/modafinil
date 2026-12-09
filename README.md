![Modafinil](modafinil-lp.png)

# Modafinil

Keep your Mac awake while AI agents run. A minimal macOS menu bar app — left-click the pill icon to toggle, right-click to configure.

[![Download](https://img.shields.io/badge/Download-v1.3.0-0099FF?style=flat-square)](https://gigaptera.com/modafinil)
[![macOS](https://img.shields.io/badge/macOS-14.0%2B-lightgrey?style=flat-square&logo=apple)](https://gigaptera.com/modafinil)
[![License](https://img.shields.io/badge/License-Free-brightgreen?style=flat-square)](https://gigaptera.com/modafinil)

---

## Download

**[gigaptera.com/modafinil](https://gigaptera.com/modafinil)**

Or directly from [GitHub Releases](https://github.com/gigaptera/modafinil/releases/latest).
Open the DMG and drag Modafinil to Applications. Apple-notarized — no security warnings.

## Features

| | |
|---|---|
| **Left-click toggle** | The pill icon breaks apart when active |
| **Auto-stop timer** | 30 min / 1 hour / 2 hours / 4 hours / 8 hours / Unlimited (localized: Japanese only when system language is Japanese) |
| **Battery guard** | **Stop below 20% battery** (on by default) pauses wakefulness only when running on internal battery at ≤20% and not charging |
| **Agent automation** | `modafinil://` URL scheme with ref-counted `hold` / `release` leases, 60-second grace period, and crash-safe TTL/PID cleanup |
| **Launch at login** | Configure from the right-click menu |
| **Lid-closed mode** | Optional privileged helper keeps a standalone MacBook awake with the lid shut (clamshell), via `pmset disablesleep` |
| **Display sleep allowed** | Lets your display sleep normally to avoid unnecessary heat and battery drain; opt in to **Keep display awake** from the right-click menu when needed |
| **No Dock icon** | Lives only in the menu bar |

## Changelog

### v1.3.0
- **`modafinil://` URL scheme for AI agent automation**: Added ref-counted `hold` / `release` leases (plus `on`, `off`, `toggle`), a 60-second grace window between turns so concurrent or back-to-back agent runs stay awake without gaps, and a 30-second background sweep that cleans up expired TTLs or vanished PIDs.
- **Stop below 20% battery**: Added an event-driven `IOKit.ps` battery guard (enabled by default, toggleable in the right-click menu) that deactivates and blocks new wake holds only when running on internal battery at ≤20% and not charging.
- **8-hour timer**: Added `8 hours` (`8時間`) to the duration menu.

### v1.2.2
- **Allow display sleep by default**: Modafinil no longer acquires `PreventUserIdleDisplaySleep` automatically, preventing unnecessary heat and battery drain during long or overnight runs.
- **Opt-in Keep display awake toggle**: Added **Keep display awake** to the right-click menu (persisted across launches and applied immediately while active without interrupting system sleep prevention or the countdown timer).

### v1.2.1
- **Reliable lid-closed (clamshell) mode** via an optional privileged helper. Enable it once from the right-click menu (a one-time approval in System Settings → Login Items). A root `LaunchDaemon` then toggles `pmset disablesleep` — the only mechanism that actually keeps a standalone MacBook awake with the lid shut. Replaces the previous best-effort `caffeinate` approach.
- The helper auto-reverts `disablesleep` whenever sleep prevention stops, or if Modafinil quits or crashes, so a lidded Mac never gets stuck awake.

### v1.2.0
- Fixed Japanese localization detection: now properly falls back to Japanese strings only when the system language is set to Japanese (using `Locale.preferredLanguages` for reliable detection even in accessory apps without `.lproj` resources).
- Bumped to 1.2.0 with the above fix.

### v1.1
- Added 30-minute option to the timer
- Added English localization (Japanese strings are shown only when the system language is set to Japanese)
- Simplified menu back to the original minimal design
- Better support for keeping the Mac awake with the lid closed on a standalone MacBook (no external display), including preventing automatic screen lock

## Requirements

- macOS 14.0 Sonoma or later
- Apple Silicon or Intel

## Build

```bash
# Local unsigned build
./build.sh

# Signed + notarized DMG (requires Developer ID certificate)
PROD=1 ./build.sh
```

## AI Agent Automation (URL Scheme & Hooks)

Modafinil registers the `modafinil://` URL scheme so scripts and AI agent hooks can keep your Mac awake only while work is running — always pass `-g` to `open` so Modafinil stays in the background:

```bash
# Acquire / refresh a named lease (default ttl=7200s, clamped 60..86400; optional pid for crash cleanup)
open -g "modafinil://hold?id=my-agent&ttl=7200&pid=$$"

# Release the lease (starts a 60s grace period once the last lease is released; override with grace=0..600)
open -g "modafinil://release?id=my-agent"
open -g "modafinil://release?id=all&grace=0"

# Manual controls (duration=30m|1h|2h|4h|8h|unlimited or seconds, display=1|0)
open -g "modafinil://on?duration=2h&display=0"
open -g "modafinil://off"
open -g "modafinil://toggle"
```

Multiple concurrent sessions are reference-counted by `id`. When the last hold is released, Modafinil waits **60 seconds** before sleeping so rapid follow-up turns or sequential tool runs don't drop wakefulness; if an agent process exits unexpectedly, Modafinil sweeps expired TTLs and dead PIDs every 30 seconds and transitions to the same 60-second grace window.

### Antigravity (`~/.gemini/config/hooks.json`)

```json
{
  "modafinil": {
    "PreInvocation": [
      {
        "type": "command",
        "command": "python3 -c 'import json,subprocess,sys,urllib.parse; d=json.loads(sys.stdin.read() or \"{}\"); cid=d.get(\"conversationId\",\"default\"); (subprocess.run([\"open\",\"-g\",\"modafinil://hold?id=\"+urllib.parse.quote(\"agy-\"+cid,safe=\"\")],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL) if d.get(\"invocationNum\",0)==0 else None); print(\"{}\")'"
      }
    ],
    "Stop": [
      {
        "type": "command",
        "command": "python3 -c 'import json,subprocess,sys,urllib.parse; d=json.loads(sys.stdin.read() or \"{}\"); cid=d.get(\"conversationId\",\"default\"); (subprocess.run([\"open\",\"-g\",\"modafinil://release?id=\"+urllib.parse.quote(\"agy-\"+cid,safe=\"\")],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL) if d.get(\"fullyIdle\") is True else None); print(\"{}\")'"
      }
    ]
  }
}
```

### Codex (`~/.codex/hooks.json`)

```json
{
  "hooks": {
    "UserPromptSubmit": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "python3 -c 'import json,subprocess,sys,urllib.parse; d=json.loads(sys.stdin.read() or \"{}\"); sid=d.get(\"session_id\",\"default\"); subprocess.run([\"open\",\"-g\",\"modafinil://hold?id=\"+urllib.parse.quote(\"codex-\"+sid,safe=\"\")],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)'"
          }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "python3 -c 'import json,subprocess,sys,urllib.parse; d=json.loads(sys.stdin.read() or \"{}\"); sid=d.get(\"session_id\",\"default\"); subprocess.run([\"open\",\"-g\",\"modafinil://release?id=\"+urllib.parse.quote(\"codex-\"+sid,safe=\"\")],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)'"
          }
        ]
      }
    ]
  }
}
```

### Claude Code (`~/.claude/settings.json`)

```json
{
  "hooks": {
    "UserPromptSubmit": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "python3 -c 'import json,subprocess,sys,urllib.parse; d=json.loads(sys.stdin.read() or \"{}\"); sid=d.get(\"session_id\",\"default\"); subprocess.run([\"open\",\"-g\",\"modafinil://hold?id=\"+urllib.parse.quote(\"claude-\"+sid,safe=\"\")],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)'"
          }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "python3 -c 'import json,subprocess,sys,urllib.parse; d=json.loads(sys.stdin.read() or \"{}\"); sid=d.get(\"session_id\",\"default\"); subprocess.run([\"open\",\"-g\",\"modafinil://release?id=\"+urllib.parse.quote(\"claude-\"+sid,safe=\"\")],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)'"
          }
        ]
      }
    ]
  }
}
```

## How it works

While active, Modafinil holds two system IOPM assertions by default:
- `PreventSystemSleep`
- `PreventUserIdleSystemSleep`

This keeps your Mac awake while letting the display sleep normally. If you also want to block display sleep and auto-lock, enable **Keep display awake** in the right-click menu to opt in to `PreventUserIdleDisplaySleep` (toggles immediately even while active). Assertions are released on deactivate. They do **not** override clamshell sleep — for the lid-closed case, see below.

## Lid-closed / Clamshell mode

Closing the lid on a MacBook with no external display always sleeps it. IOPM assertions and `caffeinate` cannot override this — the only thing that does is the system-wide `SleepDisabled` flag (`pmset -a disablesleep 1`), which requires root.

Modafinil ships an optional privileged helper (a root `LaunchDaemon`) to toggle that flag:

1. Right-click the menu bar icon → **Keep awake with lid closed…**
2. Approve the background item once in **System Settings → General → Login Items**. macOS requires this — it cannot be enabled programmatically — but the approval persists across reboots.
3. With lid-closed mode on, activating sleep prevention also sets `disablesleep`. Close the lid and the Mac stays awake.

The helper automatically clears `disablesleep` when prevention stops, or if Modafinil quits or crashes — so a lidded Mac never gets stuck awake.

### Caveats

- **Security**: preventing sleep this way also prevents the lock screen — opening the lid resumes your session without a password prompt. Use only on machines you trust (your personal dev laptop, not a shared or travel machine).
- The Mac can run warm with the lid closed. Keep it on a hard surface with good airflow; never inside a bag.
- AC power is recommended for long runs; on battery the OS fights harder to sleep.

---

Made by [Gigaptera](https://gigaptera.com) · Kobe, Japan

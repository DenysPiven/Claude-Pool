# Claude-Pool

**Your Claude Code chats as little pixel crabs living in the corner of your Mac screen.**

<p align="center"><img src="docs/demo.gif" width="820" alt="Claude-Pool crabs working, asking, finishing, flying and growing"></p>

**Typing while working · subagents on its back · `?` for questions · `done!` when finished · meditating on background tasks · asleep when seen · a one-word label in its own color per chat · hover to see the chat · click to open it · drag & throw (parachute home) · jetpack between corners · floors of crabs · any corner, size, spacing, opacity · only on the desktop where Claude is open · screensaver mode with a crowd of crabs · hidden during fullscreen video in Claude**

Every chat in the Claude desktop app (Code tab) or the Claude Code CLI gets its own crab.
At a glance you see which chats are working, which one is waiting for your answer,
which one is done — and how many subagents each of them is running.

| State | What the crab does |
|---|---|
| Working | sits at a laptop and types |
| Subagents running | mini crabs type on its back (`+N` when there are more than 3) |
| Background work (subagents / background shell after the reply) | meditates, a gear spins |
| Question or permission request | thinks, a yellow `?` bubbles over its head |
| Done | waves now and then under a green `done!` bubble |
| Seen / idle | sleeps, `zZ` |

- **Hover** a crab to see which chat it is, its project and what it is doing right now.
- **Click** it to jump straight to that chat in the Claude desktop app.
- **Drag and throw** it — it flies, opens a parachute and floats back to its floor.
- **Right-click** → Open chat · Mark as seen · Remove · Settings.
- Crabs **stay** until you remove them, so finished chats don't slip your mind.
- Crabs live in a little **house**: a few per floor, new floors stack upward, so they never pile over your composer.
- They only show on the **desktop where Claude is open** and travel with it.

## Install

1. Download `Claude-Pool.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move `Claude-Pool.app` to `~/Applications` (or `/Applications`).
3. The app is ad-hoc signed, not notarized. On first launch either right-click → **Open**, or run:
   ```bash
   xattr -dr com.apple.quarantine ~/Applications/Claude-Pool.app
   ```
4. Open it. A crab icon appears in the menu bar. Open **Settings…** and press **Install** next to *Claude Code hooks*.
5. New and resumed chats show up as crabs right away.

Requires macOS 13+ and the Claude desktop app and/or Claude Code. Works on Apple Silicon and Intel.

### Build from source

```bash
git clone https://github.com/DenysPiven/Claude-Pool.git
cd Claude-Pool
./build.sh --install        # builds a universal app into ~/Applications
open ~/Applications/Claude-Pool.app
```

Only the Xcode command line tools are needed (`xcode-select --install`).

## Settings

Menu bar crab → **Settings…** (or right-click any crab):

- **Corner** — bottom right, bottom left, top right, top left
- **Distance from side / from bottom** — move the house away from buttons, the Dock or a sidebar
- **Size** — 0.6× … 1.6×
- **Crabs per floor**, **max floors** (the rest are counted as `+N`), **floor height**, **space between crabs**
- **Opacity**
- Show subagents, bubbles, floor shelves
- Only on the desktop where Claude is open
- Show idle chats that never finished a task
- Show chat labels (word + color); right-click a crab to rename its label or change its color
- Hide during fullscreen video in Claude (needs Accessibility permission)
- Launch at login
- Install / remove the Claude Code hooks

## How it works

- **Hooks.** Claude-Pool adds small hook entries to `~/.claude/settings.json`
  (`UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PermissionRequest`, `Notification`, `Stop`,
  `SubagentStart`, `SubagentStop`, `SessionStart`, `SessionEnd`).
  Each hook runs `Claude-Pool hook`, which writes one tiny JSON file per chat to `~/.claudepool/sessions/`.
  A backup (`settings.json.claudepool-backup`) is saved next to it before each change; **Remove** in Settings takes the hooks out again.
- **Live sessions.** It also reads `~/.claude/sessions/*.json` that Claude writes for running chats,
  to know names and whether a chat is still busy.
- **Opening chats** uses the desktop app's `claude://code/continue?session=…` link.
- **Sprites.** The crab animations are read at runtime from your own installed Claude app.
  The app ships no sprite data (the GIF in `docs/` is a screen recording); if the Claude app is missing, a simple built-in crab is drawn instead.
- **Private.** Everything stays on your Mac. No network, no analytics.

### Several Macs (optional)

Each Mac writes a snapshot of its crabs to a sync folder — by default
`iCloud Drive/Claude-Pool`. Macs on the same iCloud account then show each other's crabs
on separate floors. To use another shared folder (Dropbox, a network share…), create
`~/.claudepool/config.json`:

```json
{ "syncDir": "/path/to/shared/folder", "machineName": "Studio" }
```

### Command line

```bash
~/Applications/Claude-Pool.app/Contents/MacOS/Claude-Pool dump             # print what it sees
~/Applications/Claude-Pool.app/Contents/MacOS/Claude-Pool screensaver      # turn the screensaver on/off
~/Applications/Claude-Pool.app/Contents/MacOS/Claude-Pool install-hooks
~/Applications/Claude-Pool.app/Contents/MacOS/Claude-Pool uninstall-hooks
```

## Uninstall

Settings → *Claude Code hooks* → **Remove**, quit Claude-Pool, then delete the app and `~/.claudepool`.

---

Unofficial fan project, not affiliated with or endorsed by the makers of Claude.
MIT licensed.

#!/bin/zsh
# Install devclean for macOS (cmux + Claude Code). Safe to re-run.
# Usage: ./install.sh [--dry-run]
set -euo pipefail

DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help)
      echo "Usage: $0 [--dry-run]"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

R=${0:A:h}

say() {
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[dry-run] $*"
  else
    echo "$*"
  fi
}

run_cmd() {
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[dry-run] $*"
  else
    "$@"
  fi
}

# ---------- 1. Detect environment ----------
CMUX_BIN=$(command -v cmux 2>/dev/null || true)
if [ -z "$CMUX_BIN" ] && [ -x /Applications/cmux.app/Contents/Resources/bin/cmux ]; then
  CMUX_BIN=/Applications/cmux.app/Contents/Resources/bin/cmux
fi
HAS_CMUX=0
if [ -n "$CMUX_BIN" ] || [ -d /Applications/cmux.app ]; then
  HAS_CMUX=1
fi

ORCA_BIN=$(command -v orca 2>/dev/null || true)
HAS_ORCA=0
if [ -n "$ORCA_BIN" ] || [ -d /Applications/Orca.app ]; then
  HAS_ORCA=1
fi

CLAUDE_BIN=$(command -v claude 2>/dev/null || true)
if [ -z "$CLAUDE_BIN" ] && [ -x "$HOME/.local/bin/claude" ]; then
  CLAUDE_BIN="$HOME/.local/bin/claude"
fi
HAS_CLAUDE=0
[ -n "$CLAUDE_BIN" ] && HAS_CLAUDE=1

HAS_NVM=0
[ -d "${NVM_DIR:-$HOME/.nvm}" ] && HAS_NVM=1

PM2_BIN=$(command -v pm2 2>/dev/null || true)
NODE_BIN=$(dirname "$(command -v node 2>/dev/null || echo /usr/bin/x)")

HAS_SWIFTBAR=0
if [ -d /Applications/SwiftBar.app ] || [ -d "$HOME/Applications/SwiftBar.app" ]; then
  HAS_SWIFTBAR=1
fi

PROJECTS_ROOT=""
for cand in "$HOME/Projects" "$HOME/projects" "$HOME/code" "$HOME/dev" "$HOME/src"; do
  if [ -d "$cand" ]; then
    PROJECTS_ROOT="$cand"
    break
  fi
done
if [ -z "$PROJECTS_ROOT" ]; then
  if [ -t 0 ] && [ "$DRY_RUN" -eq 0 ]; then
    printf "Projects root [%s]: " "$HOME/Projects"
    read -r ans || true
    PROJECTS_ROOT="${ans:-$HOME/Projects}"
  else
    PROJECTS_ROOT="$HOME/Projects"
  fi
fi

# Format projects_root with ~ when under $HOME for portable config.json
case "$PROJECTS_ROOT" in
  "$HOME") PROJECTS_ROOT_CFG="~" ;;
  "$HOME"/*) PROJECTS_ROOT_CFG="~/${PROJECTS_ROOT#$HOME/}" ;;
  *) PROJECTS_ROOT_CFG="$PROJECTS_ROOT" ;;
esac

echo "Environment detected:"
echo "  cmux:          $([ "$HAS_CMUX" -eq 1 ] && echo "yes (${CMUX_BIN:-/Applications/cmux.app})" || echo "no")"
echo "  Orca:          $([ "$HAS_ORCA" -eq 1 ] && echo "yes (${ORCA_BIN:-/Applications/Orca.app})" || echo "no")"
echo "  Claude Code:   $([ "$HAS_CLAUDE" -eq 1 ] && echo "yes ($CLAUDE_BIN)" || echo "no")"
echo "  nvm:           $([ "$HAS_NVM" -eq 1 ] && echo "yes" || echo "no")"
echo "  pm2:           $([ -n "$PM2_BIN" ] && echo "yes ($PM2_BIN)" || echo "no")"
echo "  SwiftBar:      $([ "$HAS_SWIFTBAR" -eq 1 ] && echo "yes" || echo "no (optional, skipping)")"
echo "  projects_root: $PROJECTS_ROOT_CFG"

# ---------- 2. Symlink CLI, optional SwiftBar plugin, and cmux sidebar ----------
run_cmd mkdir -p "$HOME/.local/bin" "$HOME/Library/LaunchAgents"
for f in devclean agents-restore; do
  run_cmd ln -sf "$R/bin/$f" "$HOME/.local/bin/$f"
done

if [ "$HAS_SWIFTBAR" -eq 1 ]; then
  run_cmd mkdir -p "$HOME/.local/share/swiftbar"
  run_cmd ln -sf "$R/swiftbar/devclean.2m.py" "$HOME/.local/share/swiftbar/devclean.2m.py"
fi

if [ "$HAS_CMUX" -eq 1 ]; then
  run_cmd mkdir -p "$HOME/.config/cmux/sidebars"
  run_cmd ln -sf "$R/cmux/sidebars/devclean.js" "$HOME/.config/cmux/sidebars/devclean.js"
fi

# ---------- 3. Build menu bar app (DevcleanBar.app) ----------
# Compile app/DevcleanBar.swift into a minimal bundle (LSUIElement: no Dock icon), ad-hoc signed
# so macOS permission prompts (controlling cmux for "jump") remember it across rebuilds of the same path.
APP="$HOME/Applications/DevcleanBar.app"
run_cmd mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
run_cmd swiftc -O -o "$APP/Contents/MacOS/DevcleanBar" "$R/app/DevcleanBar.swift"
run_cmd cp "$R/app/icon/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

if [ "$DRY_RUN" -eq 1 ]; then
  echo "[dry-run] write $APP/Contents/Info.plist (CFBundleIdentifier=com.morris.devclean-bar)"
  echo "[dry-run] codesign --force -s - $APP"
else
  cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.morris.devclean-bar</string>
  <key>CFBundleName</key><string>DevcleanBar</string>
  <key>CFBundleExecutable</key><string>DevcleanBar</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>com.morris.devclean-bar</string>
    <key>CFBundleURLSchemes</key><array><string>devclean</string></array>
  </dict></array>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Switch to a cmux workspace when you click jump.</string>
</dict></plist>
PLIST
  codesign --force -s - "$APP" >/dev/null
fi

# ---------- 4. Write ~/.config/devclean/config.json if absent ----------
CFG_DIR="$HOME/.config/devclean"
CFG_FILE="$CFG_DIR/config.json"
if [ -f "$CFG_FILE" ]; then
  say "config exists, keeping: $CFG_FILE"
else
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[dry-run] write $CFG_FILE (projects_root=$PROJECTS_ROOT_CFG)"
  else
    mkdir -p "$CFG_DIR"
    PROJECTS_ROOT_CFG="$PROJECTS_ROOT_CFG" CFG_FILE="$CFG_FILE" python3 - <<'PY'
import json, os
from pathlib import Path

cfg = {
    "projects_root": os.environ["PROJECTS_ROOT_CFG"],
    "company_dirs": [],
}
Path(os.environ["CFG_FILE"]).write_text(json.dumps(cfg, indent=2) + "\n")
PY
    echo "wrote default config: $CFG_FILE"
  fi
fi

# ---------- 5. Install and load launchd jobs (after the config, so the first run reads it) ----------
# launchd has no login-shell PATH: add node's bin dir (claude, pm2 live there with nvm).
PY_FALLBACK=$(command -v python3 2>/dev/null || echo /usr/bin/python3)
for f in "$R"/launchd/*.plist; do
  dst="$HOME/Library/LaunchAgents/${f:t}"
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[dry-run] render $f -> $dst"
    echo "[dry-run] launchctl bootout gui/$UID $dst"
    echo "[dry-run] launchctl bootstrap gui/$UID $dst"
  else
    if [ -x /opt/homebrew/opt/python@3.11/bin/python3.11 ]; then
      sed -e "s#__HOME__#$HOME#g" \
          -e "s#<string>/opt/homebrew/bin:#<string>$NODE_BIN:/opt/homebrew/bin:#" \
          "$f" > "$dst"
    else
      sed -e "s#__HOME__#$HOME#g" \
          -e "s#/opt/homebrew/opt/python@3.11/bin/python3.11#$PY_FALLBACK#g" \
          -e "s#<string>/opt/homebrew/bin:#<string>$NODE_BIN:/opt/homebrew/bin:#" \
          "$f" > "$dst"
    fi
    launchctl bootout "gui/$UID" "$dst" 2>/dev/null || true
    launchctl bootstrap "gui/$UID" "$dst"
  fi
done

# ---------- 6. Merge Claude Code SessionStart hook into ~/.claude/settings.json ----------
SETTINGS_FILE="$HOME/.claude/settings.json"
HOOK_CMD='([ -n "${CMUX_WORKSPACE_ID:-}" ] && [ -z "${ORCA_TERMINAL_HANDLE:-}" ] && nohup /usr/bin/python3 "$HOME/.local/bin/devclean" --watch >/dev/null 2>&1 &); (/usr/bin/python3 "$HOME/.local/bin/devclean" --cmux-snapshot >/dev/null 2>&1 &); f="$HOME/.claude/devclean-reminder.txt"; [ -f "$f" ] && { echo "devclean reminder: research/scratch data is waiting for the user'\''s decision. Never delete it yourself. Details:"; head -15 "$f"; }; exit 0'

SETTINGS_FILE="$SETTINGS_FILE" HOOK_CMD="$HOOK_CMD" DRY_RUN="$DRY_RUN" python3 - <<'PY'
import json, os, sys
from pathlib import Path

path = Path(os.environ["SETTINGS_FILE"])
hook_cmd = os.environ["HOOK_CMD"]
dry_run = os.environ["DRY_RUN"] == "1"

if path.exists():
    try:
        data = json.loads(path.read_text())
    except (OSError, ValueError) as e:
        print(f"warning: could not parse {path}: {e}; skipping SessionStart hook install", file=sys.stderr)
        sys.exit(0)
    if not isinstance(data, dict):
        print(f"warning: {path} is not a JSON object; skipping SessionStart hook install", file=sys.stderr)
        sys.exit(0)
else:
    data = {}

hooks = data.get("hooks")
if not isinstance(hooks, dict):
    hooks = {}
    data["hooks"] = hooks

session_start = hooks.get("SessionStart")
if not isinstance(session_start, list):
    session_start = []
    hooks["SessionStart"] = session_start

def has_devclean(entries):
    for entry in entries:
        if not isinstance(entry, dict):
            continue
        if "devclean" in (entry.get("command") or ""):
            return True
        for h in entry.get("hooks", []):
            if isinstance(h, dict) and "devclean" in (h.get("command") or ""):
                return True
    return False

if has_devclean(session_start):
    prefix = "[dry-run] " if dry_run else ""
    print(f"{prefix}Claude Code SessionStart hook already present in {path}; skipping")
    sys.exit(0)

session_start.append({
    "matcher": "",
    "hooks": [
        {
            "type": "command",
            "command": hook_cmd,
        }
    ],
})

if dry_run:
    print(f"[dry-run] merge devclean SessionStart hook into {path}")
else:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n")
    print(f"installed Claude Code SessionStart hook in {path}")
PY

# ---------- 7. Select cmux custom sidebar if CLI is present ----------
if [ -n "$CMUX_BIN" ]; then
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[dry-run] $CMUX_BIN sidebar select devclean"
  else
    "$CMUX_BIN" sidebar select devclean 2>/dev/null || true
  fi
fi

if [ "$DRY_RUN" -eq 1 ]; then
  echo "[dry-run] complete (no changes made)."
else
  echo "installed."
  if [ "$HAS_SWIFTBAR" -eq 1 ]; then
    echo "SwiftBar plugin dir: ~/.local/share/swiftbar (set it in SwiftBar > Preferences)."
  fi
fi

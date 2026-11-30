#!/bin/sh
set -e
cd "$(dirname "$0")/../.."
QA="${JUMP_QA_DIR:-/tmp/jump-qa}"
DOMAIN="io.github.denniseilander.jump.dev"
APP="build/Jump Dev.app"

down() {
  if [ -f "$QA/app.pid" ]; then
    kill "$(cat "$QA/app.pid")" 2>/dev/null || true
    rm -f "$QA/app.pid"
  fi
  if [ -f "$QA/defaults-backup.plist" ]; then
    defaults import "$DOMAIN" "$QA/defaults-backup.plist"
    rm -f "$QA/defaults-backup.plist"
  elif [ -f "$QA/defaults-empty" ]; then
    defaults delete "$DOMAIN" 2>/dev/null || true
    rm -f "$QA/defaults-empty"
  fi
}

case "${1:-up}" in
  up)
    if pgrep -f "Jump Dev.app/Contents/MacOS/Jump Dev" >/dev/null; then
      echo "Jump Dev is already running — quit it (or make qa-stop) first: one bundle id, one settings domain."
      exit 1
    fi
    ./scripts/build-app.sh debug dev >/dev/null 2>&1
    KEEP="$(mktemp -d)"
    [ -f "$QA/defaults-backup.plist" ] && mv "$QA/defaults-backup.plist" "$KEEP/"
    [ -f "$QA/defaults-empty" ] && mv "$QA/defaults-empty" "$KEEP/"
    rm -rf "$QA"
    mkdir -p "$QA"
    mv "$KEEP"/* "$QA/" 2>/dev/null || true
    python3 Tools/qa/seed.py "$QA/home"
    swift Tools/qa/icons.swift "$QA/home/.config/jump/icons"
    if [ ! -f "$QA/defaults-backup.plist" ] && [ ! -f "$QA/defaults-empty" ]; then
      if defaults read "$DOMAIN" >/dev/null 2>&1; then defaults export "$DOMAIN" "$QA/defaults-backup.plist"; else touch "$QA/defaults-empty"; fi
    fi
    defaults write "$DOMAIN" terminal.app -string "Custom command"
    defaults write "$DOMAIN" terminal.custom -string "echo {alias} >> $QA/connects.log"
    defaults write "$DOMAIN" ui.route -string "client:northwind-rental"
    defaults write "$DOMAIN" ui.selection -string "A1000002"
    [ -n "$JUMP_QA_APPEARANCE" ] && defaults write "$DOMAIN" appearance -string "$JUMP_QA_APPEARANCE"
    JUMP_HOME="$QA/home" nohup "$APP/Contents/MacOS/Jump Dev" >"$QA/app.log" 2>&1 &
    echo $! > "$QA/app.pid"
    echo "Jump Dev is running against $QA/home"
    echo "  connects:  $QA/connects.log"
    echo "  cli:       JUMP_HOME=$QA/home JUMP_DEFAULTS=$DOMAIN JUMP_URL_SCHEME=jump-dev \"$APP/Contents/Resources/jump\" …"
    echo "  stop:      make qa-stop"
    ;;
  down)
    down
    echo "Jump Dev stopped, settings restored. $QA left to read."
    ;;
esac

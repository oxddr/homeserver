#!/usr/bin/env bash
set -e

CONFIG_DIR="/root/.gemini/antigravity-cli"
SETTINGS="$CONFIG_DIR/settings.json"

mkdir -p "$CONFIG_DIR"

# Seed default settings only on first run (i.e. when the host mount is empty).
# This way user-made changes in subsequent sessions are never overwritten.
if [ ! -f "$SETTINGS" ]; then
  echo "First run: seeding default settings..."
  echo '{"tool_permission": "proceed-in-sandbox", "telemetry": false}' > "$SETTINGS"
fi

exec "$@"

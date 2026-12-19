#!/bin/bash
# Runs playthrough bots in parallel and prints their result lines.
# Usage: tools/sim/bot.sh "style=tech1 minutes=90" seeds...   (GODOT env var = Godot binary)
# Each run gets a fresh HOME, so it starts a new game and never sees a real save.
GODOT=${GODOT:-$HOME/tools/godot/Godot_v4.7.1-stable_linux.x86_64}
PROJECT=$(cd "$(dirname "$0")/../.." && pwd)
ARGS=$1; shift
SEEDS=${@:-1 2 3 4}
OUT=$(mktemp -d)
for s in $SEEDS; do
  ( H=$(mktemp -d); HOME=$H "$GODOT" --path "$PROJECT" --headless --script res://tools/sim/run_bot.gd -- $ARGS seed=$s > "$OUT/$s.log" 2>&1; rm -rf "$H" ) &
done
wait
for s in $SEEDS; do
  grep -h '^BOT_RESULT' "$OUT/$s.log" | sed 's/^BOT_RESULT //' || echo "{\"seed\":$s,\"error\":\"no result\"}"
  W=$(grep -c 'WARNING' "$OUT/$s.log"); E=$(grep -c 'SCRIPT ERROR\|^ERROR' "$OUT/$s.log")
  [ "$W$E" != "00" ] && echo "  seed $s: $W warnings, $E errors (log $OUT/$s.log)"
done

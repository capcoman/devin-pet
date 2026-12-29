#!/bin/bash
# petctl.sh — bridge between Devin lifecycle hooks and the devin-pet overlay.
# Usage: petctl.sh <start|working|done|attention|stop>   (reads hook JSON on stdin)
set -u

BIN_DIR="$(cd "$(dirname "$0")" && pwd)"
PET_HOME="$(dirname "$BIN_DIR")"
STATE_DIR="$PET_HOME/state"
SESSIONS_DIR="$STATE_DIR/sessions"
STATE_FILE="$STATE_DIR/state"
PIDFILE="$STATE_DIR/pet.pid"
BIN="$BIN_DIR/devinpet"
SRC="$BIN_DIR/main.swift"
LOG="$STATE_DIR/pet.log"

mkdir -p "$SESSIONS_DIR"

input="$(cat 2>/dev/null || true)"
sid="$(printf '%s' "$input" | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)"
[ -z "$sid" ] && sid="unknown-$$"

pet_alive() {
    [ -f "$PIDFILE" ] || return 1
    local pid
    pid="$(cat "$PIDFILE" 2>/dev/null)"
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

build_pet() {
    [ -x "$BIN" ] && return 0
    [ -f "$SRC" ] || return 0
    command -v swiftc >/dev/null 2>&1 || return 0
    swiftc -O -o "$BIN" "$SRC" >>"$LOG" 2>&1
}

launch_pet() {
    pet_alive && return 0
    build_pet
    [ -x "$BIN" ] || return 0
    nohup "$BIN" >>"$LOG" 2>&1 &
    echo $! > "$PIDFILE"
}

set_state() {
    # mtime changes trigger the pet even when the word is unchanged
    printf '%s' "$1" > "$STATE_FILE"
}

case "${1:-}" in
    start)
        touch "$SESSIONS_DIR/$sid"
        launch_pet
        set_state idle
        ;;
    working)
        touch "$SESSIONS_DIR/$sid"
        launch_pet
        set_state working
        ;;
    done)
        touch "$SESSIONS_DIR/$sid"
        launch_pet
        set_state done
        ;;
    attention)
        touch "$SESSIONS_DIR/$sid"
        launch_pet
        set_state attention
        ;;
    stop)
        rm -f "$SESSIONS_DIR/$sid"
        # pet notices the empty sessions dir, waves, and exits by itself
        ;;
    *)
        exit 0
        ;;
esac
exit 0

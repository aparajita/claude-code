#!/usr/bin/env bash
# Wake the screen, then close an IntelliJ IDEA project. It takes over the screen for a moment.
# Usage: close-ide-project.sh <path of the project directory>

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
readonly SCRIPT_DIR
readonly MAX_UNLOCK_WAIT_SECONDS=5
readonly SCREENSAVER_PROCESS=ScreenSaverEngine

is_screen_locked() {
  [[ "$(ioreg -n Root -d1)" == *'"IOConsoleLocked" = Yes'* ]]
}

# A screensaver that runs stays in front of the IDE, so clicks never reach it, and caffeinate does
# not stop one that already runs. One that asks for the password leaves the screen locked when it
# stops, which wait_for_unlocked_screen then reports.
stop_screensaver() {
  if pgrep -x "$SCREENSAVER_PROCESS" >/dev/null; then
    killall "$SCREENSAVER_PROCESS" 2>/dev/null || true
  fi
}

# macOS can unlock by itself when the display wakes, but not after the user locked the screen.
wait_for_unlocked_screen() {
  local waited=0

  while is_screen_locked; do
    if (( waited >= MAX_UNLOCK_WAIT_SECONDS )); then
      return 1
    fi

    sleep 1
    waited=$(( waited + 1 ))
  done
}

# Fail when the screen stays locked. A click does not land while the display is asleep. `-u` wakes
# the display but holds it for seconds only, so `-d` keeps it on. `-w` releases both when this
# script exits, however it exits.
wake_screen() {
  caffeinate -d -u -w "$$" >/dev/null 2>&1 &
  stop_screensaver
  wait_for_unlocked_screen
}

if [[ $# -ne 1 ]]; then
  echo "Usage: close-ide-project.sh <path of the project directory>" >&2
  exit 1
fi

if ! PROJECT_DIR="$(cd "$1" && pwd)"; then
  exit 1
fi

if ! wake_screen; then
  echo "The screen is locked, so the project is not closed. Unlock it, then run the same command again." >&2
  exit 1
fi

osascript "$SCRIPT_DIR/close-ide-project.applescript" "$PROJECT_DIR"

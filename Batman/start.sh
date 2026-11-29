#!/usr/bin/env bash
#
# A R K H A M O S   H U D   —   start.sh
# ---------------------------------------------------------------
# Same single-instance-lock logic as the sci-fi/Iron Man theme's
# start.sh (see the comment inside for why a plain pkill-by-name isn't
# enough), just with its own lock file and process group so running
# this theme never interferes with the Iron Man one if you have both
# installed.
#
# Usage:
#   ~/.config/conky/Batman/start.sh
#
# Optional env vars:
#   WEATHER_UPDATE_INTERVAL=900   (seconds; default 1800 = 30 min)
#   SENSORS_UPDATE_INTERVAL=3     (seconds; default 3)

if [[ -z "$CONKY_BATMAN_REEXEC" ]]; then
    export CONKY_BATMAN_REEXEC=1
    exec setsid "$0" "$@"
fi

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WEATHER_INTERVAL="${WEATHER_UPDATE_INTERVAL:-1800}"
SENSORS_INTERVAL="${SENSORS_UPDATE_INTERVAL:-3}"
LOCK_FILE="${XDG_RUNTIME_DIR:-/tmp}/conky-batman.pid"

if [[ -f "$LOCK_FILE" ]]; then
    OLD_PID="$(cat "$LOCK_FILE" 2>/dev/null)"
    if [[ -n "$OLD_PID" ]] && kill -0 "$OLD_PID" 2>/dev/null; then
        kill -TERM -- "-$OLD_PID" 2>/dev/null
        sleep 0.4
        kill -KILL -- "-$OLD_PID" 2>/dev/null
    fi
fi
echo $$ > "$LOCK_FILE"

chmod +x "${DIR}/weather.sh" "${DIR}/sensors.sh" 2>/dev/null

"${DIR}/weather.sh" &
"${DIR}/sensors.sh" &

(
    while true; do
        sleep "$WEATHER_INTERVAL"
        "${DIR}/weather.sh"
    done
) &

(
    while true; do
        sleep "$SENSORS_INTERVAL"
        "${DIR}/sensors.sh"
    done
) &

exec conky -c "${DIR}/conky.conf"

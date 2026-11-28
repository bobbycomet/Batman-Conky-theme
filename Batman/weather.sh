#!/usr/bin/env bash
#
# A R K H A M O S   H U D   —   weather.sh
# ---------------------------------------------------------------
# Identical logic to the sci-fi/Iron Man theme's weather.sh — this is
# the "reuse the scripts" part of the Batman theme. Only the cache
# directory changed, so the two themes don't clobber each other's
# cached weather if you ever run both.
#
# Strategy:
#   1. Ask wttr.in with NO location string — it geolocates by the
#      caller's public IP automatically.
#   2. Fall back to LOCATION in weather.conf if that fails.
#   3. Write a flat key=value cache, atomically (tmp file + mv), for
#      batcomputer.lua to read every frame — the Lua draw hook itself
#      never touches the network.

set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF_FILE="${SCRIPT_DIR}/weather.conf"
CACHE_DIR="${HOME}/.cache/conky-batman"
CACHE_FILE="${CACHE_DIR}/weather.cache"
TMP_FILE="${CACHE_FILE}.tmp"
TIMEOUT=6

FORMAT='%l|%C|%t|%f|%h|%w|%p'

# wttr.in can describe the weather in the desktop language. Only ask
# for the languages batcomputer.lua is translated to.
WTTR_LANG=""
case "${LC_ALL:-${LC_MESSAGES:-$LANG}}" in
    ru*) WTTR_LANG="ru" ;;
esac

mkdir -p "$CACHE_DIR"

# Same mutex as sensors.sh — see that file's comment for why this is a
# real lock rather than just trying to prevent duplicate processes.
exec 200>"${CACHE_DIR}/.weather.lock"
flock -w 5 200 || exit 0

fetch() {
    local location="$1"
    curl -fsS --max-time "$TIMEOUT" -A "curl" "wttr.in/${location}?format=${FORMAT}${WTTR_LANG:+&lang=${WTTR_LANG}}" 2>/dev/null
}

looks_bad() {
    local s="$1"
    [[ -z "$s" ]] && return 0
    [[ "$s" == *"Unknown location"* ]] && return 0
    [[ "$s" == *"ERROR"* ]] && return 0
    [[ "$s" == *"<html"* ]] && return 0
    return 1
}

RESULT="$(fetch "")"

if looks_bad "$RESULT"; then
    FALLBACK_LOCATION=""
    if [[ -f "$CONF_FILE" ]]; then
        # shellcheck disable=SC1090
        source "$CONF_FILE"
        FALLBACK_LOCATION="${LOCATION:-}"
    fi
    if [[ -n "$FALLBACK_LOCATION" ]]; then
        RESULT="$(fetch "$FALLBACK_LOCATION")"
    fi
fi

if ! looks_bad "$RESULT"; then
    IFS='|' read -r CITY COND TEMP FEELS HUMID WIND PRECIP <<< "$RESULT"
    {
        echo "status=ok"
        echo "city=${CITY}"
        echo "condition=${COND}"
        echo "temp=${TEMP}"
        echo "feels=${FEELS}"
        echo "humidity=${HUMID}"
        echo "wind=${WIND}"
        echo "precip=${PRECIP}"
        echo "updated=$(date +%s)"
    } > "$TMP_FILE" && mv "$TMP_FILE" "$CACHE_FILE"
else
    {
        echo "status=fail"
        echo "updated=$(date +%s)"
    } > "$TMP_FILE" && mv "$TMP_FILE" "$CACHE_FILE"
fi

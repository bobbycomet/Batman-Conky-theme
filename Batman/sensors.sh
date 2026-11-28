#!/usr/bin/env bash
#
# A R K H A M O S   H U D   —   sensors.sh
# ---------------------------------------------------------------
# Identical logic to the sci-fi/Iron Man theme's sensors.sh — CPU temp
# via lm-sensors, GPU usage/temp/VRAM via nvidia-smi or AMD sysfs, disk
# temp via smartctl. Only the cache directory differs, so the two
# themes never clobber each other's cache.

set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF_FILE="${SCRIPT_DIR}/sensors.conf"
CACHE_DIR="${HOME}/.cache/conky-batman"
CACHE_FILE="${CACHE_DIR}/sensors.cache"
TMP_FILE="${CACHE_FILE}.tmp"

DISK_DEVICE="/dev/sda"
CPU_TEMP_CHIP_PATTERN='^(coretemp-|k10temp-|cpu_thermal-|zenpower-)'

# shellcheck disable=SC1090
[[ -f "$CONF_FILE" ]] && source "$CONF_FILE"

mkdir -p "$CACHE_DIR"

# Real mutual exclusion, not just "try to prevent duplicate processes":
# whatever the reason duplicate sensors.sh instances end up running
# (leftover loops, an autostart entry firing alongside a manual
# launch, etc.), this guarantees only one of them is ever mid-write at
# a time — flock holds until this process exits, and a concurrent
# instance just waits up to 5s then quietly skips its turn rather than
# racing the tmp file out from under the other one.
exec 200>"${CACHE_DIR}/.sensors.lock"
flock -w 5 200 || exit 0

CPU_TEMP=""
if command -v sensors >/dev/null 2>&1; then
    CPU_TEMP="$(sensors -u 2>/dev/null | awk -v pat="$CPU_TEMP_CHIP_PATTERN" '
        $0 ~ pat { inchip=1; next }
        inchip && /^$/ { inchip=0 }
        inchip && /temp[0-9]+_input/ { print $2; exit }
    ')"
fi

GPU_STATUS="none"
GPU_UTIL=""; GPU_TEMP=""; GPU_VRAM_USED=""; GPU_VRAM_TOTAL=""
GPU_DEBUG=""

# Don't rely solely on `command -v` — some environments that spawn this
# script (conky's own launch context, certain autostart setups) run
# with a more restricted PATH than an interactive login shell, even
# though nvidia-smi is genuinely installed. Fall back to checking the
# usual install locations directly if PATH lookup comes up empty.
NVIDIA_SMI_BIN="$(command -v nvidia-smi 2>/dev/null)"
if [[ -z "$NVIDIA_SMI_BIN" ]]; then
    for cand in /usr/bin/nvidia-smi /usr/local/bin/nvidia-smi /opt/nvidia/bin/nvidia-smi; do
        [[ -x "$cand" ]] && NVIDIA_SMI_BIN="$cand" && break
    done
fi

if [[ -n "$NVIDIA_SMI_BIN" ]]; then
    GPU_RAW="$("$NVIDIA_SMI_BIN" --query-gpu=utilization.gpu,temperature.gpu,memory.used,memory.total \
                --format=csv,noheader,nounits 2>&1)"
    GPU_LINE="$(printf '%s\n' "$GPU_RAW" | head -n1)"
    if [[ "$GPU_LINE" =~ ^[0-9] ]]; then
        IFS=',' read -r GPU_UTIL GPU_TEMP GPU_VRAM_USED GPU_VRAM_TOTAL <<< "$GPU_LINE"
        GPU_UTIL="${GPU_UTIL// /}"; GPU_TEMP="${GPU_TEMP// /}"
        GPU_VRAM_USED="${GPU_VRAM_USED// /}"; GPU_VRAM_TOTAL="${GPU_VRAM_TOTAL// /}"
        GPU_STATUS="ok"
    else
        # nvidia-smi ran but didn't return the number we expected —
        # surface exactly what it said instead of silently giving up,
        # so this is diagnosable from the HUD itself, not just guessed at.
        GPU_DEBUG="nvidia-smi: ${GPU_RAW:0:70}"
    fi
else
    GPU_DEBUG="nvidia-smi not found in PATH or common install locations"
fi

if [[ "$GPU_STATUS" != "ok" ]]; then
    # AMD via sysfs. card0 isn't always the right GPU — on a hybrid
    # laptop (integrated + discrete) or multi-GPU system, card0 might
    # be an idle/unused adapter that legitimately always reads 0%,
    # while the GPU actually doing work is card1 or later. Set
    # GPU_DRM_CARD in sensors.conf to pin a specific one if
    # auto-detection (first card with a gpu_busy_percent file) picks
    # wrong; run `ls /sys/class/drm/` yourself to see what's available.
    CARD="${GPU_DRM_CARD:-}"
    if [[ -z "$CARD" ]]; then
        for c in /sys/class/drm/card*/device/gpu_busy_percent; do
            [[ -f "$c" ]] || continue
            CARD="$(basename "$(dirname "$(dirname "$c")")")"
            break
        done
    fi
    if [[ -n "$CARD" && -f "/sys/class/drm/${CARD}/device/gpu_busy_percent" ]]; then
        GPU_UTIL="$(cat "/sys/class/drm/${CARD}/device/gpu_busy_percent" 2>/dev/null)"
        for hw in "/sys/class/drm/${CARD}/device/hwmon/hwmon"*/temp1_input; do
            [[ -f "$hw" ]] || continue
            GPU_TEMP="$(( $(cat "$hw") / 1000 ))"
            break
        done
        if [[ -f "/sys/class/drm/${CARD}/device/mem_info_vram_used" ]]; then
            GPU_VRAM_USED="$(( $(cat "/sys/class/drm/${CARD}/device/mem_info_vram_used") / 1048576 ))"
            GPU_VRAM_TOTAL="$(( $(cat "/sys/class/drm/${CARD}/device/mem_info_vram_total") / 1048576 ))"
        fi
        [[ -n "$GPU_UTIL" ]] && GPU_STATUS="ok"
    fi
    if [[ "$GPU_STATUS" != "ok" ]]; then
        GPU_DEBUG="${GPU_DEBUG}; no /sys/class/drm/card*/device/gpu_busy_percent found either"
    fi
fi

DISK_TEMP=""
if command -v smartctl >/dev/null 2>&1; then
    DISK_TEMP="$(smartctl -A "$DISK_DEVICE" 2>/dev/null | \
        awk '/Temperature_Celsius|Airflow_Temperature_Cel/ {print $10; exit}')"
fi

{
    echo "updated=$(date +%s)"
    echo "cpu_temp=${CPU_TEMP:-}"
    echo "gpu_status=${GPU_STATUS}"
    echo "gpu_util=${GPU_UTIL:-}"
    echo "gpu_temp=${GPU_TEMP:-}"
    echo "gpu_vram_used=${GPU_VRAM_USED:-}"
    echo "gpu_vram_total=${GPU_VRAM_TOTAL:-}"
    echo "gpu_debug=${GPU_DEBUG:-}"
    echo "disk_temp=${DISK_TEMP:-}"
} > "$TMP_FILE" && mv "$TMP_FILE" "$CACHE_FILE"

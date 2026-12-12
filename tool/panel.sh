#!/bin/sh
# Read-only Android capability and process sampler. No launcher changes.
set -eu

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "Usage: $0 ADB_SERIAL [number-of-10s-samples]" >&2
  exit 64
fi
serial=$1
samples=${2:-1}
case "$samples" in ''|*[!0-9]*) exit 64 ;; esac

device() { adb -s "$serial" shell "$@"; }

device '
  for key in ro.product.model ro.build.display.id ro.build.version.sdk ro.product.cpu.abilist; do
    echo "$key $(getprop "$key")"
  done
  wm size
  wm density
  dumpsys input | grep -m 1 SurfaceOrientation
  cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME
  dumpsys sensorservice | grep -i "android.sensor.proximity(" | head -n 4
  echo "End of sensor list"
'

while [ "$samples" -gt 0 ]; do
  device 'date +%T; dumpsys meminfo nl.niek.dashboardcompanion | grep -E "TOTAL PSS|^[[:space:]]*TOTAL[[:space:]]+[0-9]|No process found"'
  samples=$((samples - 1))
  if [ "$samples" -gt 0 ]; then sleep 10; fi
done

device '
  pid=$(pidof nl.niek.dashboardcompanion)
  if [ -n "$pid" ]; then
    logcat -d --pid="$pid" -s flutter:I | grep -E "Replay |Using the .* rendering backend" || true
  fi
'

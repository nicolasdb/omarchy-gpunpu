#!/usr/bin/env bash
# Runs once when the widget starts: prints where the AMD GPU and NPU live in
# sysfs, so the widget doesn't depend on card or accel numbering.

for card in /sys/class/drm/card[0-9]*; do
  [[ $card == *-* ]] && continue
  dev=$(readlink -f "$card/device") || continue
  [[ -r $dev/gpu_busy_percent ]] || continue
  printf 'gpu\t%s\n' "$dev"
  for hw in "$dev"/hwmon/hwmon*; do
    if [[ -d $hw ]]; then
      printf 'hwmon\t%s\n' "$(readlink -f "$hw")"
      break
    fi
  done
  break
done

for accel in /sys/class/accel/accel[0-9]*; do
  [[ -e $accel ]] || continue
  dev=$(readlink -f "$accel/device") || continue
  [[ $(basename "$(readlink -f "$dev/driver")") == amdxdna ]] || continue
  printf 'npu\t%s\n' "$dev"
  printf 'npunode\t/dev/accel/%s\n' "$(basename "$accel")"
  break
done

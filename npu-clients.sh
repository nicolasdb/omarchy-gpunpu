#!/usr/bin/env bash
# Lists the programs that have the NPU open. Runs only while the popup is
# open. Without root, only this user's own programs can be seen.

node=${1:-}
[[ $node =~ ^/dev/accel/accel[0-9]+$ ]] || exit 0

find /proc/[0-9]*/fd -maxdepth 1 -lname "$node" 2>/dev/null |
  awk -F/ '!seen[$3]++ { print $3 }' |
  while read -r pid; do
    name=$(cat "/proc/$pid/comm" 2>/dev/null) || continue
    printf 'client\t%s\t%s\n' "$pid" "$name"
  done

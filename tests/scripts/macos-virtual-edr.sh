#!/bin/bash
# Live integration check. Run in an idle macOS GUI session on Apple Silicon.
set -euo pipefail
helper=${1:?Pass the path to the built vd_helper}; tmp=$(mktemp -d); pid=''
cleanup() { if [[ -n $pid ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; fi; rm -f "$tmp/id"; rmdir "$tmp"; }
trap cleanup EXIT
[[ ! -e /tmp/sunshine_vd_id ]] || { echo 'End the running virtual desktop first.' >&2; exit 1; }
"$helper" 1920 1080 60 2x >"$tmp/id" & pid=$!
for ((i=0; i<100; ++i)); do [[ -s $tmp/id ]] && break; sleep .1; done
id=$(cat "$tmp/id"); [[ $id =~ ^[1-9][0-9]*$ ]]
if "$helper" --edr 0 >/dev/null; then echo 'Invalid display accepted' >&2; exit 1; fi
for mode in initial HDR SDR HDR; do
  case $mode in HDR) kill -USR1 "$pid";; SDR) kill -USR2 "$pid";; esac
  matched=0
  for ((i=0; i<25; ++i)); do
    if value=$("$helper" --edr "$id") && awk -v v="$value" -v mode="$mode" 'BEGIN { exit !(mode == "HDR" ? v > 1 : v == 1) }'; then matched=1; break; fi
    sleep .1
  done
  echo "$mode headroom=${value:-unknown}"; [[ $matched == 1 ]]
done

#!/bin/bash
# Exercise the real serial store from independent processes without starting a display.
set -euo pipefail
src=$(cd "$(dirname "$0")/../../src/platform/macos" && pwd)
tmp=$(mktemp -d); trap 'chmod -R u+rwX "$tmp"; rm -r "$tmp"' EXIT
cat > "$tmp/read.m" <<'OBJC'
#import "virtual_display_serial.h"
int main(int argc, char **argv) {
  @autoreleasepool {
    uint32_t value = virtualDisplaySerial([NSString stringWithUTF8String:argv[1]]);
    printf("%08x\n", value);
    return value == 0;
  }
}
OBJC
xcrun clang -fobjc-arc -I"$src" "$tmp/read.m" -framework Foundation -o "$tmp/read"
d="$tmp/state"; file="$d/serial"; pids=()
for i in {1..12}; do "$tmp/read" "$d" > "$tmp/$i.out" & pids+=("$!"); done
for pid in "${pids[@]}"; do wait "$pid"; done
[[ $(sort -u "$tmp"/*.out) == "$(cat "$file")" && $(cat "$file") != 00000000 ]]
printf 'fedcba98\n' > "$file"; [[ $("$tmp/read" "$d") == fedcba98 ]]
for invalid in bad 00000000 deadbeef0; do
  echo "$invalid" > "$file"; v=$("$tmp/read" "$d"); [[ $v != 00000000 && $v == "$(cat "$file")" ]]
done
chmod 000 "$file"; v=$("$tmp/read" "$d"); [[ -r $file && $v == "$(cat "$file")" ]]
echo bad > "$file"; chmod 500 "$d"; if "$tmp/read" "$d"; then exit 1; fi
printf 'Serial store checks passed\n'

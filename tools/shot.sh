#!/bin/bash
# shot.sh <name> : simulator screenshot -> re/shots/<name>.jpg (<= 1000 px tall, small for review)
P="$(cd "$(dirname "$0")/.." && pwd)"
U=${SIM_UDID:-35709B85-04A0-4FF5-ACF8-7EB0E7F77CE6}
mkdir -p "$P/re/shots"
xcrun simctl io "$U" screenshot --type=png "/tmp/gr_$1_$$.png" >/dev/null 2>&1
sips -Z 1000 -s format jpeg "/tmp/gr_$1_$$.png" --out "$P/re/shots/$1.jpg" >/dev/null 2>&1
rm -f "/tmp/gr_$1_$$.png"
echo "$P/re/shots/$1.jpg"

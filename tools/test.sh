#!/bin/bash
# Runs the unit tests (core + contract tests for EVERY game) on a simulator. Env: SIM_UDID, DD.
P="$(cd "$(dirname "$0")/.." && pwd)"
U=${SIM_UDID:-35709B85-04A0-4FF5-ACF8-7EB0E7F77CE6}
DD=${DD:-build/dd}
cd "$P"
xcodebuild -project GameRoom.xcodeproj -scheme GameRoomLab -destination "id=$U" -derivedDataPath "$DD" \
  CODE_SIGNING_ALLOWED=NO test 2>&1 | grep -E "error:|GAMEROOM-SELFTEST|FAIL|failed|passed|Executed|TEST (SUCCEEDED|FAILED)" | grep -vE "^\s*$|Test Case .* passed" | head -80

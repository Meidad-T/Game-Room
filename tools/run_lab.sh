#!/bin/bash
# Build, install and launch Game Room Lab on a simulator. Extra args go to the app, e.g.:
#   tools/run_lab.sh -game hoops -auto YES
# Env: SIM_UDID (default GR Main), DD (DerivedData dir, default build/dd), NOBUILD=1 to skip building.
set -e
P="$(cd "$(dirname "$0")/.." && pwd)"
U=${SIM_UDID:-35709B85-04A0-4FF5-ACF8-7EB0E7F77CE6}
DD=${DD:-build/dd}
cd "$P"
if [ -z "$NOBUILD" ]; then
  xcodebuild -project GameRoom.xcodeproj -scheme GameRoomLab -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$DD" CODE_SIGNING_ALLOWED=NO build 2>&1 \
    | grep -E 'error:|BUILD (SUCCEEDED|FAILED)' | sort -u
fi
xcrun simctl boot "$U" 2>/dev/null || true
xcrun simctl install "$U" "$DD/Build/Products/Debug-iphonesimulator/GameRoomLab.app"
xcrun simctl launch --terminate-running-process "$U" com.meidadtroper.gameroom.lab "$@"

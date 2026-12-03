#!/bin/zsh
set -euo pipefail
HERE="${0:A:h}"
: "${JAVA_HOME:?Set JAVA_HOME to a JDK 17 installation}"
: "${ANDROID_HOME:?Set ANDROID_HOME to your Android SDK}"
GRADLE="${GRADLE:-gradle}"
"$GRADLE" -p "$HERE" --no-daemon assembleDebug
echo "APK: $HERE/app/build/outputs/apk/debug/app-debug.apk"

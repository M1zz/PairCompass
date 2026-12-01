#!/bin/sh
# 스토어 원본 캡처 — 체험 장면을 실행 인자로 고정해 언어마다 같은 그림을 찍는다.
# 사용: sh scripts/capture_screenshots.sh <시뮬레이터 UDID> <빌드된 .app 경로>
set -e
U="$1"; APP="$2"; ID=com.devkoan.PairCompass
cd "$(git rev-parse --show-toplevel)"
xcrun simctl install "$U" "$APP"
xcrun simctl privacy "$U" grant location "$ID"
xcrun simctl location "$U" set 37.5663,126.9779
xcrun simctl status_bar "$U" override --time 9:41 --batteryLevel 100 --batteryState charged --cellularBars 4 --wifiBars 3
for lang in ko en; do
  if [ "$lang" = ko ]; then loc=ko_KR; name=서연; else loc=en_US; name=Mia; fi
  mkdir -p "docs/screenshots/raw/$lang"
  for scene in mutual facingMe aiming group; do
    xcrun simctl terminate "$U" "$ID" 2>/dev/null || true
    xcrun simctl launch "$U" "$ID" -AppleLanguages "($lang)" -AppleLocale "$loc" \
      -ScreenshotScene "$scene" -displayName "$name" >/dev/null
    sleep 6
    xcrun simctl io "$U" screenshot "docs/screenshots/raw/$lang/$scene.png" >/dev/null 2>&1
  done
done

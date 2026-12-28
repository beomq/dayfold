#!/bin/bash
set -euo pipefail

# Dayfold만 HealthKit을 사용한다. 위젯에는 건강 정보 권한이 없다.
app="${1:?Dayfold.app 경로를 지정하세요.}"
for key in NSHealthShareUsageDescription NSHealthUpdateUsageDescription; do
  if ! purpose="$(plutil -extract "$key" raw -expect string "$app/Info.plist")" ||
     [[ ! "$purpose" =~ [^[:space:]] ]]; then
    echo "$(basename "$app")/Info.plist에 $key 안내 문구가 없거나 비어 있습니다." >&2
    exit 1
  fi
done

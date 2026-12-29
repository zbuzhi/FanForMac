#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
case "${1:-build}" in
    test|preview|build|package) ;;
    *) echo "Usage: ./build.sh [test|preview|package]" >&2; exit 2 ;;
esac
app=FanForMac.app
bin="$app/Contents/MacOS"
resources="$app/Contents/Resources"
mkdir -p .build
target=arm64-apple-macosx15.0
cc=(clang -target "$target" -Wall -Wextra -Werror -O2 -c)
swift=(swiftc -target "$target" -module-cache-path .build/ModuleCache -warnings-as-errors)
common=(-import-objc-header Sources/SMC.h -framework IOKit Sources/Fans.swift)
control=(-Xcc -DCONTROL Sources/Control.swift .build/SMC-control.o)
monitor=(Sources/{Metrics,Processes,Preferences,MenuDisplay}.swift .build/SMC.o .build/Usage.o)
ui=(Sources/{Authorization,Model,Dashboard,Settings,ProcessView}.swift .build/Identity.swift)

"${cc[@]}" -DCONTROL Sources/SMC.c -o .build/SMC-control.o
"${cc[@]}" Sources/SMC.c -o .build/SMC.o
"${cc[@]}" Sources/Usage.c -o .build/Usage.o
"${swift[@]}" "${common[@]}" "${control[@]}" Tests/ControlTests.swift -o .build/tests
FFM_LANG=zh .build/tests
"${swift[@]}" -O "${common[@]}" "${control[@]}" Sources/Helper.swift -o .build/fanctl
codesign --force --sign - --options runtime .build/fanctl
digest=$(shasum -a 256 .build/fanctl | cut -d' ' -f1)
echo "let helperDigest = \"$digest\"" > .build/Identity.swift
"${swift[@]}" "${common[@]}" "${monitor[@]}" Sources/Authorization.swift .build/Identity.swift Tests/{MetricsTests,FeatureTests}.swift -o .build/metrics-tests
.build/metrics-tests
if [[ "${1:-}" == "test" ]]; then exit 0; fi

if [[ "${1:-}" == "preview" ]]; then
    "${swift[@]}" "${common[@]}" "${monitor[@]}" "${ui[@]}" BuildTools/Preview.swift -o .build/preview
    FFM_LANG=zh .build/preview
    FFM_LANG=en .build/preview
    exit 0
fi

mkdir -p "$bin" "$resources"
cp .build/fanctl .build/fanctl-signed
mv .build/fanctl-signed "$bin/fanctl"
"${swift[@]}" -O "${common[@]}" "${monitor[@]}" "${ui[@]}" Sources/App.swift -o .build/FanForMac-ui
mv .build/FanForMac-ui "$bin/FanForMac"
"${swift[@]}" BuildTools/Icon.swift -o .build/draw-icon
.build/draw-icon .build/AppIcon.iconset
iconutil -c icns .build/AppIcon.iconset -o "$resources/AppIcon.icns"
cp BuildTools/Info.plist "$app/Contents/"
codesign --force --sign - --options runtime "$app"
codesign --verify --deep --strict "$app"
plutil -lint "$app/Contents/Info.plist"
[[ "$(shasum -a 256 "$bin/fanctl" | cut -d' ' -f1)" == "$digest" ]]
nm -gU "$bin/FanForMac" > .build/ui-symbols
if grep -E '_smc_(maximum|flag)$' .build/ui-symbols; then
    echo "Unexpected SMC write function in the UI" >&2
    exit 1
fi
echo "$PWD/$app"
if [[ "${1:-}" == "package" ]]; then
    mkdir -p dist
    version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
    archive="FanForMac-$version-macos-arm64.zip"
    ditto -c -k --norsrc --keepParent "$app" "dist/$archive"
    (cd dist && shasum -a 256 "$archive" > "$archive.sha256" && shasum -a 256 -c "$archive.sha256")
fi

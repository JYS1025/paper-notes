#!/bin/zsh
# 다른 사람에게 나눠 줄 앱을 만든다. Apple 칩과 Intel Mac에서 모두 돌고, 결과는 apple/build/dist에 놓인다.
# 쓰는 법: ./package.sh [판 번호]
set -e
cd "$(dirname "$0")"
[[ -d /Applications/Xcode.app ]] && export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
name="Paper Notes"; version=${1:-$(sed -n 's/.*MARKETING_VERSION = \([0-9.]*\);.*/\1/p' PaperNotes.xcodeproj/project.pbxproj | head -1)}
out=build/dist; rm -rf "$out"; mkdir -p "$out/dmg"
# 내 컴퓨터의 폴더 이름이 앱 안에 남지 않게 경로를 바꿔 적는다
xcodebuild -quiet -project PaperNotes.xcodeproj -scheme PaperNotes -configuration Release -derivedDataPath build/package -destination 'generic/platform=macOS' \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD 2>/dev/null || echo 1)" \
  OTHER_SWIFT_FLAGS="\$(inherited) -Xfrontend -disable-dynamic-actor-isolation -file-prefix-map $PWD=paper-notes -debug-prefix-map $PWD=paper-notes" ${=XCODE_ARGS} build
app="$out/dmg/$name.app"; ditto "build/package/Build/Products/Release/$name.app" "$app"
strip -S -x "$app/Contents/MacOS/PaperNotes"
codesign --force --options runtime --sign - "$app"
codesign --verify --strict "$app"
if strings -a "$app/Contents/MacOS/PaperNotes" | grep -q "$HOME"; then echo "앱 안에 내 폴더 이름이 남아 있습니다. 나눠 주지 마세요."; exit 1; fi
ln -s /Applications "$out/dmg/Applications"
dmg="$out/Paper-Notes-$version.dmg"
hdiutil create -quiet -volname "$name" -srcfolder "$out/dmg" -ov -format UDZO "$dmg"
rm -rf "$out/dmg"
(cd "$out" && shasum -a 256 "$(basename "$dmg")" | tee "$(basename "$dmg").sha256")

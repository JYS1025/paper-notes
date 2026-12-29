#!/bin/zsh
# Mac 앱을 빌드해 응용 프로그램 폴더에 넣는다. 자료는 ~/Library/Application Support/PaperNotes에 따로 있어서 바뀌지 않는다.
set -e
cd "$(dirname "$0")"
[[ -d /Applications/Xcode.app ]] && export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
name="Paper Notes.app"
xcodebuild -quiet -project PaperNotes.xcodeproj -scheme PaperNotes -configuration Release -derivedDataPath build build
app="build/Build/Products/Release/$name"
# 이 Mac에서만 쓰므로 인증서 없이 서명한다. 개발자 계정이 필요 없고 암호도 묻지 않는다.
codesign --force --options runtime --sign - "$app"
if pgrep -xq PaperNotes; then echo "Paper Notes가 켜져 있습니다. 앱을 종료한 뒤 다시 실행하세요."; exit 1; fi
id() { defaults read "$1/Contents/Info" CFBundleIdentifier 2>/dev/null }
if [[ -e "/Applications/$name" && "$(id "/Applications/$name")" != io.github.jys1025.papernotes ]]; then echo "/Applications/$name 은 다른 앱입니다. 덮어쓰지 않았습니다."; exit 1; fi
rm -rf "/Applications/$name"
ditto "$app" "/Applications/$name"
# 예전 이름으로 설치한 것이 남아 있으면 치운다. 같은 앱인지 식별자로 확인한다.
old="/Applications/논문 노트.app"
if [[ -d "$old" && "$(id "$old")" == io.github.jys1025.papernotes ]]; then rm -rf "$old"; fi
# 아이콘이 바뀌었을 때 Launchpad가 예전 그림을 계속 보여 주지 않게, 옮긴 뒤에 바뀌었다고 알린다
sleep 2; touch "/Applications/$name"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/$name"
echo "/Applications/$name 에 설치했습니다."

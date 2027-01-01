# Mac에 설치하기

macOS 15 이상이면 Apple 칩과 Intel Mac에서 모두 쓸 수 있습니다.

## 내려받아 설치하기

1. [최신 판](https://github.com/JYS1025/paper-notes/releases/latest)에서 `Paper-Notes-….dmg`를 내려받아 엽니다.
2. **Paper Notes**를 옆의 **Applications** 폴더로 끌어다 놓습니다.
3. 응용 프로그램 폴더에서 Paper Notes를 엽니다. 처음에는 Apple이 확인하지 않은 앱이라며 열리지 않습니다. **완료**를 눌러 닫습니다.
4. **시스템 설정 > 개인정보 보호 및 보안**을 열고 아래로 내려, Paper Notes 옆의 **그래도 열기**를 누릅니다. 이 단추는 앱을 열려고 한 뒤 약 1시간 동안만 보입니다.
5. 로그인 암호를 넣고 **그래도 열기**(또는 **열기**)를 누릅니다. 다음부터는 바로 열립니다.

### 왜 이 경고가 나오나요?

Apple에 돈을 내고 등록한 개발자만 앱을 Apple에 미리 확인받을 수 있습니다. Paper Notes는 개인이 무료로 나누는 앱이라 이 확인을 받지 않았습니다. 이 저장소의 릴리스에서 받은 파일이 아니면 열지 마세요. 마음이 놓이지 않으면 아래처럼 직접 만들어 쓸 수 있습니다.

## 직접 만들어 설치하기

Xcode 16.3 이상이 필요하고, Apple 개발자 계정은 필요 없습니다. 이렇게 설치하면 경고가 나오지 않습니다.

```bash
git clone https://github.com/JYS1025/paper-notes.git
cd paper-notes/apple
./install.sh
```

## AI 연결하기

AI 기능은 쓰고 계신 계정으로 답을 받습니다. 앱의 **설정 > AI**에서 하나를 고릅니다.

- **ChatGPT**: Plus나 Pro 요금제가 필요합니다. 앱에서 로그인합니다.
- **Claude**: 먼저 [Claude Code](https://code.claude.com/docs/en/setup)를 설치하고 로그인해 둡니다.

AI를 연결하지 않아도 읽기, 칠하기, 메모, 핵심 노트, 번역과 나란히 보기, 그래프는 모두 쓸 수 있습니다.

## 새 판으로 바꾸기, 지우기

- 새 판은 같은 방법으로 덮어 설치합니다. 논문과 메모는 그대로 남습니다.
- 지울 때는 앱을 휴지통에 넣습니다. 논문과 메모까지 지우려면 `~/Library/Application Support/PaperNotes` 폴더도 지웁니다.

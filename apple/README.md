# Paper Notes (논문 노트 Mac 앱)

웹 앱을 대신할 SwiftUI 앱. macOS 15부터 돌아가고, Xcode 16.3 이상으로 빌드한다.

```bash
./install.sh     # 빌드해서 응용 프로그램에 넣기
```

- `PaperKit` 화면과 무관한 부분: 기록 저장(SQLite), 합치는 규칙, 서버와 주고받기, PDF의 글 읽기와 문장 나누기(`Text`), 원문과 번역의 짝, 핵심 노트
- `PaperNotes` 창, 메뉴, 설정. `TestHook.swift`는 디버그 빌드에서만 들어간다.
- 창은 하나이고 논문은 그 안의 탭으로 연다(`MainWindow.swift`, 탭을 여닫는 일은 `AppModel`과 `Tabs.swift`). 탭마다 `Desk` 하나와 되돌리기 하나를 따로 둔다. 열어 둔 탭은 앱을 다시 켜도 남는다.
- 앱 타깃은 `-disable-dynamic-actor-isolation`으로 빌드한다. macOS 15의 SwiftUI는 움직임 효과가 도는 동안 `ForEach` 같은 목록의 내용을 다른 스레드에서 만드는데, Swift 6의 실행 중 검사가 이것을 오류로 보고 앱을 끈다. 그래서 목록 안에서는 모델을 읽지 말고 밖에서 꺼낸 값만 쓰고, 모델을 바꾸는 일은 `withAnimation`으로 감싸지 않는다.
- 색, 유리판, 단추의 기준값은 `Theme.swift`에 있고 웹 앱의 `src/ui/tokens.css`와 같다. 한쪽을 고치면 다른 쪽도 고친다.
- 합치는 규칙은 웹 앱의 `src/sync`와, 문장, 짝, 노트의 규칙은 `src/lib`의 `layout.ts`, `sentences.ts`, `align.ts`, `note.ts`와 같아야 한다. 한쪽을 고치면 다른 쪽도 고친다.

아이콘 원본은 `icon/icon.svg`이고, 16과 32픽셀은 뭉개지지 않게 굵게 그린 `icon/icon-small.svg`를 쓴다. 여기서 뽑은 PNG가 `PaperNotes/Assets.xcassets`에 있다.

기록은 `~/Library/Application Support/PaperNotes`에 있다. 이 앱이 모르는 항목도 그대로 지킨다.

```bash
cd PaperKit
swift test                                                    # 규칙
node ../../tests/server/supabase.ts 54321                     # 다른 창에서 시험용 서버를 켜고
PAPER_SERVER=http://localhost:54321 swift test                # 서버와 주고받기까지
node ../../tests/server/chatgpt.ts 54380                      # 가짜 ChatGPT를 켜고
PAPER_AI=http://127.0.0.1:54380 swift test                    # 로그인과 요약까지
                                                              # 가짜 Claude Code는 node가 있으면 저절로 쓴다
```

Apple 개발자 계정은 필요 없다. 인증서 없이 서명하므로 이 Mac에서만 쓸 수 있고, 다른 Mac에서는 거기서 다시 빌드한다. 로그인 정보는 자료 폴더의 `login.json`에 나만 읽을 수 있게 둔다.

## 표시를 저장하는 형식

웹 앱의 PDF 엔진(EmbedPDF)이 쓰는 주석 기록을 그대로 읽고 쓴다(`PaperKit/Marks.swift`). 그래서 이미 칠한 표시를 옮길 필요가 없다.

- 기록 이름에 쪽의 PDF 객체 번호가 들어간다. PDFKit은 이 번호를 알려 주지 않아 `PageObjects.swift`가 파일에서 직접 읽는다. 읽지 못하는 파일이면 칠하기를 막는다.
- 자리는 CropBox의 왼쪽 위에서 잰 점 단위이고, 돌린 쪽도 돌리기 전 좌표다.
- 고칠 때마다 `rev.n`을 하나 올린다. 두 기기의 변경이 겹치면 `Merge.settle`이 정하며, 웹 앱의 `settle`과 같아야 한다.
- 어느 문장을 칠했는지(`sentences`)는 비워 보낸다. 웹 앱이 그 논문을 열 때 채운다.

## PDF에서 글을 읽는 방법

PDFKit은 글자를 화면 자리로 다시 늘어놓아서 단과 그림이 섞이면 문장이 끊긴다. 그래서 차례와 자리는 PDF의 그리기 명령에서 직접 읽고(`Text/TextRuns.swift`), 글자는 PDFKit에서 받아 그 차례에 맞춘다(`Text/PageReader.swift`). 줄과 빈칸을 만드는 규칙은 웹 앱의 PDF 엔진(PDFium)에 맞췄다.

- 읽은 글은 `text` 표에 저장하고 서버에 보내지 않는다. 나누는 규칙을 바꾸면 `Document.version`을 올린다.
- 표시가 어느 문장 위에 있는지는 자리로 찾는다. 서버의 `sentences` 번호는 웹 앱의 것이라 쓰지 않는다.
- 공개 논문 네 편과 시험 문서 여섯 편에서 절 제목과 참고문헌은 웹 앱과 모두 같고, 본문 문장은 98.7% 이상 같다. 다른 문장은 대부분 `⊤`, `⟨` 같은 기호를 웹 엔진이 다르게 읽은 것이다. 기준 파일을 `PAPER_TEXT`로 주면 `ReadingTests`가 95%를 넘는지 확인한다.

## AI 요약, 묻기, 관계 찾기

ChatGPT나 Claude로 요약하고, 논문에 대해 묻고, 논문끼리의 관계를 찾는다. ChatGPT는 요금제로 쓴다. 규격은 https://developers.openai.com/siwc/token-sharing-open-source 이고, 로그인과 요청은 `PaperKit/ChatGPT.swift`, 보내는 글과 답을 읽는 규칙은 `PaperKit/Summary.swift`(요약), `PaperKit/Chat.swift`(묻기), `PaperKit/Relate.swift`(관계)에 있다.

- 로그인은 브라우저에서 하고 `127.0.0.1`로 돌아온다. 비밀 키는 없다. 표는 자료 폴더의 `chatgpt.json`에 나만 읽을 수 있게 둔다.
- 논문의 문장에 번호를 붙여 보내고, 답의 줄마다 달린 번호가 실제 문장일 때만 근거로 보여 준다. 참고문헌과 표 안의 글자는 보내지 않는다.
- 표시와 메모는 "내 메모를 반영해 만들기"를 누르거나, 물을 때 "내 표시와 메모도 보내기"를 켰을 때만 논문 뒤에 붙여 보낸다. 고른 대목을 두고 물으면 그 글은 물음과 함께 보낸다.
- 물을 때마다 논문을 맨 앞에 두고 최근 말 16개까지 함께 보낸다. 답의 번호는 `[[12, 15]]`로 받는다.
- 관계를 찾을 때는 논문마다 첫머리, 다른 논문을 말하는 곳, 서론과 결론의 문장부터 골라 보낸다. 서로 인용했는지는 앱이 참고문헌에서 직접 확인해 알려 준다. 양쪽 논문에 근거 문장이 없는 제안과, 확인되지 않은 인용은 버린다.
- 제안은 `hint` 표에만 있다가 받아들이면 연결 기록이 되어 동기화된다. 이때 `by`는 `ai`이고, 근거 문장은 `proofs`에 적는다. 넘긴 제안은 다시 나오지 않는다.
- 요약은 고칠 수 있는 문서다(`PaperNotes/SummaryDoc.swift`). 내가 쓰거나 고친 줄은 `mine`으로 적어 두고, 다시 만들 때 AI가 쓴 줄만 바꾼다. 고친 것은 모두 ⌘Z로 되돌린다.
- AI가 쓴 글의 굵은 글씨와 수식은 `PaperKit/Text/Rich.swift`가 가려내고, LaTeX 수식은 `MathText.swift`가 읽어 `MathDraw.swift`가 macOS의 STIX Two Math 글꼴로 그린다. 외부 라이브러리는 쓰지 않는다. 모르는 명령은 이름을 그대로 보여 준다. PAPER_MATH에 폴더를 주고 `swift test --filter RichTests`를 돌리면 눈으로 볼 그림이 나온다.
- 의문으로 칠했거나 메모에 물음표가 있는 표시는 Q1, Q2로 따로 보내고, 답, 연구 질문, 확인 방법 줄로 받는다. 줄에는 어느 표시에서 나왔는지 적는다.
- 요약은 `summary` 표에, 대화는 `talk` 표에 저장하고 서버에 보내지 않는다. 내 메모와 섞지 않는다.
- 요금제 사용이 받아 주는 항목이 정해져 있다. `temperature`나 `max_output_tokens`를 넣으면 거절당한다.
- Claude는 앱 안에서 로그인을 받는 것을 허용하지 않는다. 그래서 사용자가 직접 설치하고 로그인한 Claude Code를 `claude -p`로 불러 쓴다(`PaperKit/ClaudeCode.swift`). 앱은 로그인 정보를 읽지 않고, API 키가 환경에 있어도 넘기지 않는다. 도구, 설정, 확장, 기록은 모두 끈다.

## 지금 되는 것

라이브러리, 폴더, PDF 넣기, 동기화. 논문을 탭으로 열기. 논문 탭에서 목차, 쪽 그림, 본문 검색, 네 가지 형광펜, 밑줄, 메모, 실행 취소, 다른 기기에서 이어 읽기. 핵심 노트 패널과 전체 노트, 원문과 번역 묶기, 나란히 보기, 표시를 담은 PDF와 Markdown 내보내기. 논문 사이의 연결과 전체 그래프, 인용을 누른 뒤 읽던 자리로 돌아오기, 글이 없는 자리에 메모 붙이기, 프린트, 설정과 단축키 표. ChatGPT나 Claude로 만드는 논문 요약, 논문에 묻기, 논문끼리의 관계 찾기.

필기는 웹 앱에서 만든 것을 보여 주기만 한다. 다음 단계는 iPad다.

논문 탭의 명령은 `PaperNotes/Commands.swift`의 `Command` 한 곳에 적는다. 메뉴 막대, 단축키, 도움말의 단축키 표가 모두 이것을 본다. 메뉴는 펼치기 전까지 켜짐과 꺼짐이 예전 상태일 수 있어서, 단축키는 창이 먼저 받는다(`AppModel.press`). 연결 기록의 `marks`(근거로 고른 표시)는 Mac 앱만 쓰는 항목이고, 웹 앱은 그대로 지켜 준다.

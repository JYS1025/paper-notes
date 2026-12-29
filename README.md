<p align="center"><img src="docs/icon.png" width="112" alt="Paper Notes 아이콘"></p>
<h1 align="center">Paper Notes</h1>
<p align="center">논문 PDF에 남긴 표시와 메모를, 앞뒤 문장과 함께 핵심 노트로 모아 주는 개인용 앱</p>

![핵심 노트. 칠한 문장이 앞뒤 문장과 함께 절마다 모이고, 오른쪽에 메모가 있다](docs/note.png)

논문을 읽으며 칠한 문장은 나중에 그 문장만 보아서는 뜻을 알기 어렵다. Paper Notes는 칠한 대목을 앞뒤 문장과 함께 절 순서대로 정리한다. 번역본에 칠해도 노트에는 원문이 들어간다.

Mac 앱(SwiftUI)과 웹 앱(React)이 있고, 같은 계정으로 로그인하면 자료가 맞춰진다. 지금 iPad에서는 웹 앱을 홈 화면에 추가해서 쓴다.

## 할 수 있는 것

- **읽기와 표시** 네 가지 형광펜(핵심, 방법, 결과, 의문), 밑줄, 메모, 목차, 본문 검색. 인용을 눌러 참고문헌을 본 뒤 읽던 자리로 돌아온다.
- **핵심 노트** 칠한 문장을 논문 순서나 종류별로 모아 본다. 노트의 문장을 누르면 PDF의 그 자리로 간다.
- **원문과 번역** 영어 PDF와 한국어 PDF를 한 편으로 묶어 나란히 본다. 한쪽에 칠하면 다른 쪽의 같은 문장에도 옅게 표시된다.
- **연결** 논문 사이의 관계(확장함, 다르게 봄, 인용함 등)를 이유와 함께 잇고 그래프로 본다.
- **라이브러리** 폴더와 읽기 상태로 정리하고, 제목과 메모로 찾는다. Mac 앱에서는 논문을 탭으로 연다.
- **내보내기** 표시를 담은 PDF와 Markdown 노트.
- **연결이 없어도 동작** 자료는 기기에 있고, 로그인했을 때만 서버와 맞춘다.

| 라이브러리 | 전체 그래프 |
|---|---|
| ![논문 목록](docs/library.png) | ![논문 사이의 관계를 그린 그래프](docs/graph.png) |

화면 속 논문은 시험용으로 지어낸 글이다.

## Mac 앱 설치

macOS 15 이상과 Xcode 16.3 이상이 필요하다. Apple 개발자 계정은 없어도 된다.

```bash
git clone https://github.com/JYS1025/paper-notes.git
cd paper-notes/apple
./install.sh
```

빌드해서 응용 프로그램 폴더에 `Paper Notes.app`을 넣는다. 인증서 없이 서명하므로 빌드한 Mac에서만 쓸 수 있다. 구조와 저장 형식은 [apple/README.md](apple/README.md)에 있다.

## 웹 앱 실행

Node.js 24를 쓴다. 배포도 같은 버전으로 한다.

```bash
npm install
npm run dev      # http://localhost:5178
npm test         # 문장 나누기, 번역 짝, 노트, 동기화 규칙, 서버 권한
npm run build    # 타입 검사와 배포용 빌드
```

`main`에 올리면 GitHub Actions가 시험한 뒤 GitHub Pages에 배포한다. 파일 해시와 오프라인 저장이 보안 연결을 요구해서 `https`나 `localhost`에서만 동작한다.

## 기기끼리 맞추기

각자 만든 [Supabase](https://supabase.com) 프로젝트를 쓴다. 만드는 방법은 [SETUP.md](SETUP.md)에 있고, 표와 권한은 [supabase/schema.sql](supabase/schema.sql)을 실행하면 된다. 이 저장소에는 논문, 메모, 계정 정보, 비밀 키가 들어 있지 않다.

- 기록마다 마지막으로 맞춘 값을 기억하고, 바뀐 항목만 보낸다. 같은 항목을 두 기기에서 고치면 나중 것이 남는다.
- 같은 메모를 두 기기에서 고치면 밀려난 쪽을 30일 동안 보관한다. 한쪽이 지우고 한쪽이 고치면 고친 쪽을 살린다.
- ‘이 기기에만 보관’한 논문은 보내지 않는다. 이미 보냈으면 서버에서 내용을 지운다.

## 문장 짝 파일

원문과 번역의 문장 짝은 앱이 추정한다. 번역을 만들 때 짝을 `pairs.json`으로 함께 저장해 두었다면, PDF와 같이 넣어 그대로 쓸 수 있다.

```json
{ "pairs": [{ "en": ["Original sentence."], "ko": ["번역 문장.", "둘로 나뉜 문장."], "sure": true }] }
```

## 코드 구성

| 위치 | 내용 |
|---|---|
| `apple/PaperKit` | Mac 앱의 규칙: 기록 저장(SQLite), 동기화, PDF 글 읽기, 문장 나누기, 노트 |
| `apple/PaperNotes` | Mac 앱의 화면: 창과 탭, 메뉴와 단축키, 설정 |
| `src/lib` | 웹 앱의 규칙: 쪽 구조 읽기, 문장 나누기, 번역 짝, 핵심 노트 |
| `src/pdf` | PDF 엔진(EmbedPDF) 연결: 주석 저장, 글자 위치 |
| `src/sync` | 합치는 규칙(`merge.ts`)과 주고받기(`sync.ts`) |
| `src/views`, `src/ui` | 웹 앱의 화면과 모양의 기준값(`tokens.css`) |
| `supabase` | 서버의 표, 권한, PDF 보관함 |
| `tests` | 웹 앱의 시험. `tests/server`는 실제 Postgres 엔진에서 `schema.sql`을 돌리는 시험용 서버 |

문장을 나누고 합치는 규칙은 Mac 앱과 웹 앱이 같아야 한다. 한쪽을 고치면 다른 쪽도 고친다. 웹 앱에서 문장 나누는 규칙을 바꾸면 `src/lib`의 `TEXT_VERSION`을, Mac 앱에서는 `Document.version`을 올려 저장된 논문을 다시 읽게 한다.

## 아직 안 되는 것

- iPad용 네이티브 앱. 만들 계획이고, 그때까지는 웹 앱을 쓴다.
- Mac 앱에서 손 필기 쓰기. 웹 앱에서 쓴 필기를 보여 주기만 한다.
- AI로 요약하거나 논문에 묻기.

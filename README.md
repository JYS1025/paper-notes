# Paper Notes (논문 노트)

논문 PDF를 읽으며 남긴 표시와 메모를 핵심 노트로 모으는 개인용 웹 앱. Apple Human Interface Guidelines를 기준으로 만들었다.

```bash
npm install
npm run dev      # http://localhost:5178
npm test         # 문장 나누기, 번역 짝, 노트, 주소, 동기화 규칙과 서버 권한
npm run build    # 타입 검사와 배포용 빌드
```

- `src/lib` 화면과 무관한 로직: 쪽 구조 읽기(`layout.ts`), 문장 나누기, 번역 짝 맞추기, 핵심 노트, 라이브러리. 문장을 나누는 규칙을 바꾸면 `TEXT_VERSION`을 올린다. 저장된 논문은 앱을 켤 때 다시 읽는다.
- `src/pdf` PDF 엔진(EmbedPDF) 연결: 주석 저장, 글자 위치, 표시 기록
- `src/views` 창: 라이브러리, 논문(읽기, 핵심 노트, 연결), 전체 그래프
- `src/sync` 동기화: 합치는 규칙(`merge.ts`)과 주고받기(`sync.ts`)
- `supabase/schema.sql` 서버의 표, 권한, PDF 보관함. 처음 설정은 [SETUP.md](SETUP.md)
- `tests/server` 시험용 Supabase. 진짜 Postgres 엔진에서 `schema.sql`을 그대로 실행한다. `node tests/server/supabase.ts 54321`
- `src/ui` HIG 기준값(`tokens.css`), 모양, 공통 부품

자료는 브라우저의 IndexedDB에 있고, 로그인하면 Supabase와 맞춘다. 서버가 없어도 모두 동작한다.

- 기록마다 마지막으로 맞춘 값(`base`)을 두고, 지금 값과 다른 항목만 보낸다. 같은 항목을 양쪽에서 고치면 나중 것이 남는다.
- 주석은 엔진이 매긴 판 번호로 견준다. 메모가 겹치면 밀려난 쪽을 30일 동안 `past`에 두고, 한쪽이 지우고 한쪽이 고치면 고친 쪽을 살린다.
- ‘이 기기에만 보관’한 논문은 보내지 않는다. 이미 보냈으면 서버에서 내용을 지운다.

`https` 또는 `localhost`에서만 동작한다. 파일 해시와 오프라인 저장이 보안 연결을 요구하기 때문이다.

## pairs.json

번역 PDF와 함께 넣으면 문장 짝을 추정하지 않고 그대로 쓴다.

```json
{ "pairs": [{ "en": ["Original sentence."], "ko": ["번역 문장.", "둘로 나뉜 문장."], "sure": true }] }
```

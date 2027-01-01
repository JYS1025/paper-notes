<p align="center"><img src="docs/icon.png" width="112" alt="Paper Notes icon"></p>
<h1 align="center">Paper Notes</h1>
<p align="center">A personal app that collects your highlights and memos from research papers into one note, with the surrounding sentences kept</p>

<p align="center"><a href="https://github.com/JYS1025/paper-notes/releases/latest"><b>Download for Mac</b></a> · <a href="docs/install.ko.md">한국어 설치 안내</a></p>

![The note view. Highlighted passages are grouped by section with the sentences around them, and memos sit on the right](docs/note.png)

A highlighted sentence is hard to understand later when you see it on its own. Paper Notes shows each highlight with the sentences before and after it, in the order of the paper's sections. If you highlight a translated copy, the note still shows the original text.

There is a Mac app (SwiftUI) and a web app (React). Sign in to both with the same account and they stay in sync. On iPad, use the web app from the home screen for now.

The interface is in Korean.

## Features

- **Reading and marking.** Four highlighter types (key point, method, result, question), underlines, memos, table of contents, and full-text search. Click a citation to see the reference, then go back to where you were reading.
- **Notes.** View your highlights in paper order or grouped by type. Click a sentence in the note to jump to it in the PDF.
- **Original and translation.** Add an English PDF and its Korean translation in any order: the app recognizes the pair and bundles them, with an undo. Then read them side by side. A highlight in one also appears faintly on the matching sentence in the other.
- **Links.** Connect papers by how they relate (extends, disagrees, cites, and so on), record why, and see them as a graph.
- **AI summary.** Turn a paper into a Korean summary document with your own ChatGPT plan or with Claude Code, including the implementation details worth reusing. Each line links to the sentences it is based on, and you can edit, add, move or delete lines. LaTeX formulas are rendered. If you let it read your memos, it answers your marked questions or develops them into research questions.
- **Ask about a paper.** Chat about the open paper in the side panel, or select a passage and ask about it. Answers link to the sentences they come from. When a picture explains better than text, the answer includes a diagram or a small interactive figure, such as a slider or a step-by-step view.
- **AI on iPad, through your Mac.** Request a summary or ask a question in the web app, and your Mac app makes the answer with the account you connected there. Answers wait until the Mac is awake and the app is running.
- **Find links with AI (Mac app).** Compare papers and get suggested links with a reason and the sentences behind them. A suggestion becomes a link only when you accept it.
- **Library.** Sort papers into folders and by reading status, and search titles and memos. The Mac app opens papers in tabs.
- **Export.** Save a PDF with your marks in it, or a Markdown note.
- **Works offline.** Everything is stored on the device. It syncs with the server only when you are signed in.

| Library | Graph |
|---|---|
| ![List of papers](docs/library.png) | ![Graph of how the papers are related](docs/graph.png) |

The papers in the screenshots were written for testing.

## Install the Mac app

You need macOS 15 or later. The download runs on both Apple silicon and Intel Macs.

1. Get the `.dmg` from the [latest release](https://github.com/JYS1025/paper-notes/releases/latest), open it, and drag Paper Notes to Applications.
2. Open the app. macOS blocks it the first time because it is not notarized: notarization requires a paid Apple Developer account, which this project does not have.
3. Within an hour, go to System Settings > Privacy & Security, scroll down, and click **Open Anyway** next to Paper Notes. After that it opens normally.

Only open a copy that you downloaded from this repository's releases. Each release lists the file's SHA-256 checksum.

### Build it yourself

If you would rather build from source, you need Xcode 16.3 or later, but not an Apple Developer account. An app that you build this way opens without the warning.

```bash
git clone https://github.com/JYS1025/paper-notes.git
cd paper-notes/apple
./install.sh
```

The script builds the app and puts `Paper Notes.app` in your Applications folder. `./package.sh` makes the disk image for a release. See [apple/README.md](apple/README.md) (in Korean) for the app's structure and storage format.

## Run the web app

Use Node.js 24, the same version the deployment uses.

```bash
npm install
npm run dev      # http://localhost:5178
npm test         # sentence splitting, translation pairs, notes, sync rules, server permissions
npm run build    # type check and production build
```

Pushing to `main` runs the tests and deploys to GitHub Pages through GitHub Actions. The app works only on `https` or `localhost`, because file hashing and offline storage need a secure connection.

## Sync between devices

Sync uses your own [Supabase](https://supabase.com) project. Follow [SETUP.md](SETUP.md) (in Korean) to create one, then run [supabase/schema.sql](supabase/schema.sql) to add the tables and permissions. This repository contains no papers, memos, account details, or secret keys.

- Each record remembers the last synced values, and only the fields that changed are sent. If two devices change the same field, the later change wins.
- If two devices edit the same memo, the replaced version is kept for 30 days. If one device deletes a mark and another edits it, the edit is kept.
- Papers set to stay on this device are never sent. If a paper was already sent, its contents are removed from the server.

## AI features

Choose ChatGPT or Claude in the AI tab in Settings or in the AI panels next to a paper.

- **ChatGPT** (Plus or Pro). Sign in from the app. Sign-in happens in your browser, and requests go straight from your Mac to OpenAI using [Sign in with ChatGPT](https://developers.openai.com/siwc/token-sharing-open-source).
- **Claude.** The app runs the [Claude Code](https://code.claude.com/docs/en/setup) that you installed and signed in to yourself, with its tools and settings turned off. The app has no Claude sign-in and never reads your Claude credentials. Usage counts toward your own Claude account. Anthropic's [terms](https://code.claude.com/docs/en/legal-and-compliance) do not name this kind of local app explicitly, so check them before you rely on it.

What is sent and what stays on your Mac:

- The text of a paper is sent only when you press the summary button, ask a question, or look for links. Looking for links sends selected sentences from each paper compared, not your highlights or memos. Questions also send the recent part of that conversation.
- Your highlights and memos are sent only if you choose "내 메모를 반영해 만들기" (make the summary with my memos), or turn on "내 표시와 메모도 보내기" (also send my highlights and memos) for questions, which is off by default. Lines you wrote or edited in a summary are sent along with your memos so that they are not repeated. A passage you select to ask about is sent with that question.
- Papers set to stay on this device are never sent.
- The ChatGPT sign-in tokens and suggested links stay on your Mac. A link you accept is synced like any other link.
- Summaries and conversations are synced through your own Supabase project so that you can read them on iPad. This starts once the server has the current `schema.sql`. Until then they stay on your Mac.
- Making a summary again replaces only the lines the AI wrote. Lines you wrote or edited stay.
- Figures in answers are HTML written by the AI. They run in an isolated frame that has no network access and cannot read your library. Values the AI made up for illustration are supposed to be labelled as examples, but check them against the paper.
- Summaries, answers and suggested links cite the sentences they came from, and the app drops any citation that does not match a real sentence. AI can still be wrong, so check the cited sentences.

### AI on iPad

The web app cannot sign in to ChatGPT or run Claude Code, so it asks your Mac. The request goes into your Supabase project, the Mac app picks it up, and the answer comes back the same way. No AI sign-in or key leaves the Mac.

1. If you set up Supabase before January 2027, run [`supabase/schema.sql`](supabase/schema.sql) again in the SQL Editor. Your data is kept.
2. Sign in to sync in both apps, and connect ChatGPT or Claude in the Mac app.
3. Keep the Mac awake with Paper Notes running. You can turn this off with "iPad의 부탁에 답하기" (answer requests from iPad) in the AI tab in Settings.

## Sentence pair file

The app works out which sentences match between the original and the translation. If you saved the pairs as `pairs.json` when you made the translation, add that file along with the PDF and the app uses it instead.

```json
{ "pairs": [{ "en": ["Original sentence."], "ko": ["번역 문장.", "둘로 나뉜 문장."], "sure": true }] }
```

## Code layout

| Path | Contents |
|---|---|
| `apple/PaperKit` | Mac app logic: storage (SQLite), sync, reading text from PDFs, sentence splitting, notes, AI features |
| `apple/PaperNotes` | Mac app interface: window and tabs, menus and shortcuts, settings |
| `src/lib` | Web app logic: page layout, sentence splitting, translation pairs, notes |
| `src/pdf` | PDF engine (EmbedPDF) integration: saving annotations, text positions |
| `src/sync` | Merge rules (`merge.ts`) and data exchange (`sync.ts`) |
| `src/views`, `src/ui` | Web app interface and design tokens (`tokens.css`) |
| `supabase` | Server tables, permissions, and PDF storage |
| `tests` | Web app tests. `tests/server` holds test servers: one runs `schema.sql` on a real Postgres engine, the others imitate ChatGPT and Claude Code |

The Mac app and the web app must split sentences and merge changes by the same rules, so a change to one needs the same change in the other. After changing how sentences are split, raise `TEXT_VERSION` in `src/lib` for the web app or `Document.version` for the Mac app, so that saved papers are read again.

## Not available yet

- A native iPad app. It is planned; until then, use the web app.
- Handwriting in the Mac app. It only shows handwriting made in the web app.
- AI in the web app without a Mac, and finding links with AI in the web app.

## License

[MIT](LICENSE)

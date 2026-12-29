<p align="center"><img src="docs/icon.png" width="112" alt="Paper Notes icon"></p>
<h1 align="center">Paper Notes</h1>
<p align="center">A personal app that collects your highlights and memos from research papers into one note, with the surrounding sentences kept</p>

![The note view. Highlighted passages are grouped by section with the sentences around them, and memos sit on the right](docs/note.png)

A highlighted sentence is hard to understand later when you see it on its own. Paper Notes shows each highlight with the sentences before and after it, in the order of the paper's sections. If you highlight a translated copy, the note still shows the original text.

There is a Mac app (SwiftUI) and a web app (React). Sign in to both with the same account and they stay in sync. On iPad, use the web app from the home screen for now.

The interface is in Korean.

## Features

- **Reading and marking.** Four highlighter types (key point, method, result, question), underlines, memos, table of contents, and full-text search. Click a citation to see the reference, then go back to where you were reading.
- **Notes.** View your highlights in paper order or grouped by type. Click a sentence in the note to jump to it in the PDF.
- **Original and translation.** Bundle an English PDF with its Korean translation and read them side by side. A highlight in one also appears faintly on the matching sentence in the other.
- **Links.** Connect papers by how they relate (extends, disagrees, cites, and so on), record why, and see them as a graph.
- **Library.** Sort papers into folders and by reading status, and search titles and memos. The Mac app opens papers in tabs.
- **Export.** Save a PDF with your marks in it, or a Markdown note.
- **Works offline.** Everything is stored on the device. It syncs with the server only when you are signed in.

| Library | Graph |
|---|---|
| ![List of papers](docs/library.png) | ![Graph of how the papers are related](docs/graph.png) |

The papers in the screenshots were written for testing.

## Install the Mac app

You need macOS 15 or later and Xcode 16.3 or later. You do not need an Apple Developer account.

```bash
git clone https://github.com/JYS1025/paper-notes.git
cd paper-notes/apple
./install.sh
```

The script builds the app and puts `Paper Notes.app` in your Applications folder. The app is signed without a certificate, so it is meant to run only on the Mac that built it. See [apple/README.md](apple/README.md) (in Korean) for its structure and storage format.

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

## Sentence pair file

The app works out which sentences match between the original and the translation. If you saved the pairs as `pairs.json` when you made the translation, add that file along with the PDF and the app uses it instead.

```json
{ "pairs": [{ "en": ["Original sentence."], "ko": ["번역 문장.", "둘로 나뉜 문장."], "sure": true }] }
```

## Code layout

| Path | Contents |
|---|---|
| `apple/PaperKit` | Mac app logic: storage (SQLite), sync, reading text from PDFs, sentence splitting, notes |
| `apple/PaperNotes` | Mac app interface: window and tabs, menus and shortcuts, settings |
| `src/lib` | Web app logic: page layout, sentence splitting, translation pairs, notes |
| `src/pdf` | PDF engine (EmbedPDF) integration: saving annotations, text positions |
| `src/sync` | Merge rules (`merge.ts`) and data exchange (`sync.ts`) |
| `src/views`, `src/ui` | Web app interface and design tokens (`tokens.css`) |
| `supabase` | Server tables, permissions, and PDF storage |
| `tests` | Web app tests. `tests/server` is a test server that runs `schema.sql` on a real Postgres engine |

The Mac app and the web app must split sentences and merge changes by the same rules, so a change to one needs the same change in the other. After changing how sentences are split, raise `TEXT_VERSION` in `src/lib` for the web app or `Document.version` for the Mac app, so that saved papers are read again.

## Not available yet

- A native iPad app. It is planned; until then, use the web app.
- Handwriting in the Mac app. It only shows handwriting made in the web app.
- AI summaries and questions about a paper.

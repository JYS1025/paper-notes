import { alive, db, sha256, uid, type Lang, type Paper, type PdfFile } from '../db';
import { readPages } from '../pdf/engine';
import { align, likeness, norm, pairsFromFile, type PairFile } from './align';
import { pieces, readDocument, sentencesIn, TEXT_VERSION } from './sentences';
import { recase } from './text';

const hangul = (t: string) => (t.match(/[가-힣]/g)?.length ?? 0) / Math.max(1, t.replace(/\s/g, '').length);
export const guessLang = (text: string): Lang => (hangul(text) > 0.2 ? 'ko' : 'en');
export const arxivId = (text: string) => text.match(/arXiv:\s*(\d{4}\.\d{4,5})/i)?.[1] ?? null;

export function guessTitle(meta: string | null, seen: string, first: string, fileName: string): string {
  const m = meta?.trim(), named = m && m.length > 6 && !/^(untitled|microsoft word|.*\.(tex|dvi|docx?|pdf|html?))/i.test(m) ? m : null;
  // 첫 쪽의 가장 큰 글씨를 먼저 믿는다. 글자가 같으면 대소문자가 제대로 된 파일 정보를 쓴다.
  if (seen.length > 6 && seen.length < 300) return named && norm(named) === norm(seen) ? named : seen;
  if (named) return named;
  const lines = first.split('\n').map((l) => l.trim()).filter((l) => l.length > 8 && !/^arXiv:/i.test(l));
  return (lines[0] && lines[0].length < 160 ? lines[0] : null) ?? fileName.replace(/\.pdf$/i, '');
}

export type AddResult = { paper: Paper; file: PdfFile; duplicate: boolean; twin: Paper | null; /** 묻지 않고 묶어도 될 만큼 확실한지 */ sure: boolean };

export async function addPdf(source: File, options: { folderId?: string; paperId?: string } = {}): Promise<AddResult> {
  const bytes = await source.arrayBuffer();
  const hash = await sha256(bytes);
  const same = alive(await db.files.where('sha256').equals(hash).toArray())[0];
  if (same) {
    const paper = await db.papers.get(same.paperId);
    if (paper && !paper.deletedAt) return { paper, file: same, duplicate: true, twin: null, sure: false };
  }
  const read = await readPages(bytes);
  const text = read.pages.map((p) => p.text).join('\n'), { sentences, sections, title: seen } = readDocument(read.pages), lang = guessLang(text), now = Date.now();

  let paper = options.paperId ? await db.papers.get(options.paperId) : undefined;
  let twin: Paper | null = null, sure = false, best = 0;
  if (!paper) {
    for (const f of alive(await db.files.toArray())) {
      if (f.lang === lang) continue;
      const p = await db.papers.get(f.paperId), t = await db.texts.get(f.id);
      if (!p || p.deletedAt || !t || alive(await db.files.where('paperId').equals(p.id).toArray()).some((x) => x.lang === lang)) continue;
      // 비슷한 논문이 여럿이면 가장 잘 맞는 것을 고른다
      const no = arxivId(text), l = likeness(sentences, t.sentences, !!no && no === arxivId(t.sentences.map((s) => s.text).join('\n')));
      if (l.same && l.score > best) { twin = p; sure = l.sure; best = l.score; }
    }
    paper = {
      id: uid(), title: recase(guessTitle(read.title, seen, read.pages[0]?.text ?? '', source.name), text), authors: read.author ?? '', year: '', status: 'todo',
      folderIds: options.folderId ? [options.folderId] : [], lang, page: { en: 0, ko: 0 }, createdAt: now, updatedAt: now,
    };
  }
  const file: PdfFile = { id: uid(), paperId: paper.id, lang, name: source.name, sha256: hash, pages: read.pages.length, createdAt: now, updatedAt: now, cover: read.cover };
  await db.transaction('rw', [db.papers, db.files, db.bytes, db.texts], async () => {
    await db.papers.put(paper!); await db.files.put(file); await db.bytes.put({ id: file.id, bytes }); await db.texts.put({ id: file.id, paperId: paper!.id, sentences, sections, v: TEXT_VERSION });
  });
  if (options.paperId) await makePairs(paper.id);
  return { paper, file, duplicate: false, twin, sure };
}

/** 따로 들어온 번역본을 원래 논문에 합친다. 돌려주는 일을 하면 다시 나뉜다. */
export async function mergeInto(fromId: string, intoId: string): Promise<() => Promise<void>> {
  const now = Date.now(), own = async (t: typeof db.files | typeof db.texts | typeof db.marks) => (await t.where('paperId').equals(fromId).primaryKeys()) as string[];
  const moved = { files: await own(db.files), texts: await own(db.texts), marks: await own(db.marks) };
  await db.transaction('rw', [db.papers, db.files, db.texts, db.marks], async () => {
    await db.files.where('paperId').equals(fromId).modify({ paperId: intoId, updatedAt: now });
    await db.texts.where('paperId').equals(fromId).modify({ paperId: intoId });
    await db.marks.where('paperId').equals(fromId).modify({ paperId: intoId, updatedAt: now });
    await db.papers.update(fromId, { deletedAt: now, updatedAt: now });
  });
  await makePairs(intoId);
  return async () => {
    const t = Date.now();
    await db.transaction('rw', [db.papers, db.files, db.texts, db.marks, db.pairs], async () => {
      for (const id of moved.files) await db.files.update(id, { paperId: fromId, updatedAt: t });
      for (const id of moved.texts) await db.texts.update(id, { paperId: fromId });
      for (const id of moved.marks) await db.marks.update(id, { paperId: fromId, updatedAt: t });
      await db.papers.update(fromId, { deletedAt: undefined, updatedAt: t });
      await db.pairs.delete(intoId);
    });
  };
}

/** 묶음을 푼다. 번역본은 새 논문이 되고, 표시는 직접 칠한 PDF 쪽에 남는다. */
export async function separate(paperId: string) {
  const paper = await db.papers.get(paperId), files = alive(await db.files.where('paperId').equals(paperId).toArray());
  const ko = files.find((f) => f.lang === 'ko');
  if (!paper || !ko || files.length < 2) return;
  const id = uid(), now = Date.now();
  await db.transaction('rw', [db.papers, db.files, db.texts, db.marks, db.pairs], async () => {
    await db.papers.put({ ...paper, id, title: `${paper.title} (번역)`, lang: 'ko', createdAt: now, updatedAt: now });
    await db.papers.update(paperId, { lang: 'en', updatedAt: now });
    await db.files.update(ko.id, { paperId: id, updatedAt: now });
    await db.texts.update(ko.id, { paperId: id });
    await db.marks.where('fileId').equals(ko.id).modify({ paperId: id, updatedAt: now });
    await db.pairs.delete(paperId);
  });
}

export async function makePairs(paperId: string, given?: PairFile) {
  const files = alive(await db.files.where('paperId').equals(paperId).toArray());
  const en = files.find((f) => f.lang === 'en'), ko = files.find((f) => f.lang === 'ko');
  if (!en || !ko) return null;
  const a = (await db.texts.get(en.id))?.sentences ?? [], b = (await db.texts.get(ko.id))?.sentences ?? [];
  const guess = align(a, b), source = given ?? (await db.pairs.get(paperId))?.file;
  if (source) {
    // 짝 파일에 없는 문장은 추정한 짝으로 채운다
    const file = pairsFromFile(source, a, b), en1 = new Set(file.pairs.flatMap((p) => p.en)), ko1 = new Set(file.pairs.flatMap((p) => p.ko));
    const r = { missing: file.missing, pairs: [...file.pairs, ...guess.filter((p) => !p.en.some((n) => en1.has(n)) && !p.ko.some((n) => ko1.has(n)))] };
    await db.pairs.put({ id: paperId, ...r, source: 'file', file: source });
    return { pairs: file.pairs, missing: file.missing };
  }
  const r = { pairs: guess, missing: 0 };
  await db.pairs.put({ id: paperId, ...r, source: 'guess' });
  return r;
}

/** 서버에서 받은 PDF를 넣고 글을 읽는다. */
export async function storePdf(file: PdfFile, bytes: ArrayBuffer) {
  const read = await readPages(bytes), { sentences, sections } = readDocument(read.pages);
  await db.transaction('rw', [db.files, db.bytes, db.texts], async () => {
    await db.texts.put({ id: file.id, paperId: file.paperId, sentences, sections, v: TEXT_VERSION });
    await db.files.update(file.id, { cover: read.cover }); await db.bytes.put({ id: file.id, bytes });
  });
  await makePairs(file.paperId);
}

/** 문장을 나누는 규칙이 바뀐 뒤 처음 켤 때, 저장된 논문을 다시 읽고 표시를 새 문장에 잇는다. */
export async function refreshTexts() {
  const changed = new Set<string>();
  for (const f of alive(await db.files.toArray())) {
    const old = await db.texts.get(f.id), saved = await db.bytes.get(f.id);
    if (!saved || !old || old.v === TEXT_VERSION) continue;
    const { sentences, sections } = readDocument((await readPages(saved.bytes)).pages), now = Date.now();
    const marks = (await db.marks.where('fileId').equals(f.id).toArray()).map((m) => {
      const near = [...new Set(m.sentences.flatMap((n) => (old.sentences[n] ? pieces(old.sentences[n]).flatMap((p) => sentencesIn(sentences, p.page, p.start, p.end)) : [])))], q = norm(m.quote);
      const fit = q ? near.filter((s) => { const t = norm(s.text); return t.includes(q) || q.includes(t) || q.includes(t.slice(0, 24)) || q.includes(t.slice(-24)) || t.includes(q.slice(0, 24)); }) : near;
      return { ...m, sentences: (fit.length ? fit : near).map((s) => s.n).sort((a, b) => a - b), updatedAt: now };
    });
    await db.transaction('rw', [db.texts, db.marks], async () => { await db.texts.put({ ...old, sentences, sections, v: TEXT_VERSION }); await db.marks.bulkPut(marks); });
    changed.add(f.paperId);
  }
  for (const id of changed) await makePairs(id);
}

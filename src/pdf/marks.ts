import { decodeSyncKey, encodeSyncKey } from '@embedpdf/engine';
import type { AnnotationRef } from '@embedpdf/engine';
import { db, type Mark, type PdfFile } from '../db';
import { kindFromColor } from '../lib/kinds';
import { sentencesIn } from '../lib/sentences';
import { handleOf } from './engine';
import { pageText, textUnderQuads, toOffset } from './geometry';

const TEXT_MARKS = new Set(['highlight', 'underline', 'strikeout', 'squiggly']);
const SHOWN = new Set([...TEXT_MARKS, 'text', 'ink', 'free-text', 'square', 'circle', 'line']);

type Read = {
  subtype: string; ref: AnnotationRef; page: { objectNumber: number }; rect: { x: number; y: number; width: number; height: number };
  color?: string | null; contents?: string | null; reply?: unknown; createdAt?: string | null; quadPoints?: Parameters<typeof textUnderQuads>[2];
};

let queue = Promise.resolve();
/** PDF 안의 주석 목록을 핵심 노트의 기록과 맞춘다. 겹쳐 부르면 차례대로 처리한다. */
export const syncMarks = (file: PdfFile, list: readonly unknown[]) => (queue = queue.then(() => run(file, list as readonly Read[])).catch((e) => console.error('표시를 저장하지 못했습니다.', e)));

async function run(file: PdfFile, list: readonly Read[]) {
  const doc = handleOf(file.id);
  if (!doc) return;
  const { pages } = await doc.pages.list();
  const order = new Map(pages.map((p, i) => [p.ref.objectNumber, i]));
  const sentences = (await db.texts.get(file.id))?.sentences ?? [];
  const known = new Map((await db.marks.where('fileId').equals(file.id).toArray()).map((m) => [m.id, m]));
  const seen = new Set<string>();
  const now = Date.now();
  const put: Mark[] = [];

  for (const a of list) {
    if (a.reply || !SHOWN.has(a.subtype)) continue;
    const syncKey = await doc.sync.keyOf(a.ref);
    if (!syncKey) continue;
    const key = encodeSyncKey(syncKey), id = `${file.id}:${key}`;
    seen.add(id);
    const page = order.get(a.page.objectNumber) ?? 0;
    const memo = a.contents ?? '';
    const kind = a.subtype === 'highlight' ? kindFromColor(a.color) : null;
    const old = known.get(id);
    // Mac 앱에서 칠한 것은 어느 문장인지 모른 채로 온다. 여기서 문장을 찾아 노트에 앞뒤 문맥이 나오게 한다.
    const bare = TEXT_MARKS.has(a.subtype) && !old?.sentences?.length;
    const same = !!old && !old.deletedAt && old.memo === memo && old.kind === kind && old.subtype === a.subtype && Math.abs(old.y - a.rect.y) < 0.5;
    if (same && !bare) continue;
    let quote = old?.quote ?? '', ids = old?.sentences ?? [];
    if (!old || !quote || bare) {
      if (TEXT_MARKS.has(a.subtype) && a.quadPoints) {
        const t = await textUnderQuads(file.id, page, a.quadPoints);
        if (t) { quote = t.quote; ids = sentencesIn(sentences, page, t.start, t.end).map((s) => s.n); }
      } else {
        // 필기나 메모는 겹친 글을 찾는다. 겹친 글이 없으면 같은 높이의 옆 글을 본다.
        const p = await pageText(file.id, page), { x, y, width: w, height: h } = a.rect, found = new Set<number>();
        for (const at of [[0.5, 0.5], [0, 0.5], [1, 0.5], [0.25, 0], [0.75, 0], [0.25, 1], [0.75, 1]]) {
          const c = p?.layout.charAt({ x: x + w * at[0], y: y + h * at[1] });
          if (p && c !== null && c !== undefined) { const o = toOffset(p, c); for (const s of sentencesIn(sentences, page, o, o + 1)) found.add(s.n); }
        }
        for (let d = 12; p && !found.size && d <= 240; d += 12) for (const at of [x - d, x + w + d]) {
          const c = p.layout.charAt({ x: at, y: y + h / 2 });
          if (c !== null) { const o = toOffset(p, c); for (const s of sentencesIn(sentences, page, o, o + 1)) found.add(s.n); }
        }
        ids = [...found].sort((q, r) => q - r);
      }
    }
    if (same && !ids.length && quote === old.quote) continue;
    put.push({
      id, paperId: file.paperId, fileId: file.id, lang: file.lang, key, subtype: a.subtype, page, kind, quote, sentences: ids, memo,
      y: a.rect.y, createdAt: old?.createdAt ?? (a.createdAt ? Date.parse(a.createdAt) || now : now), updatedAt: now,
    });
  }
  const gone = [...known.values()].filter((m) => !seen.has(m.id) && !m.deletedAt).map((m) => ({ ...m, deletedAt: now, updatedAt: now }));
  if (put.length || gone.length) await db.marks.bulkPut([...put, ...gone]);
}

/** 기록의 열쇠로 지금 열린 문서의 주석을 찾는다. */
export async function refOfMark(mark: Mark): Promise<AnnotationRef | null> {
  const doc = handleOf(mark.fileId);
  if (!doc) return null;
  const key = decodeSyncKey(mark.key);
  return key ? doc.sync.refOf(key) : null;
}

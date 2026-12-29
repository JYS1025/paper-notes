import { charRangeForTextOffsets, localEngine, parseSyncSnapshot, stringifySyncSnapshot } from '@embedpdf/engine';
import { db } from '../db';
import type { PageText } from '../lib/layout';
import { unnumber, unpage } from '../lib/text';

const base = localEngine();
type Handle = Awaited<ReturnType<typeof openSynced>>;
const openSynced = (input: Parameters<typeof base.open>[0], options?: object) => base.open(input, { ...options, sync: 'client' });
const handles = new Map<string, Handle>();

/** 뷰어가 여는 모든 문서에 변경 기록을 켠다. 이 기록을 기기에 저장하고, 나중에 서버로 보낸다. */
export const engine = new Proxy(base, {
  get(target, key) {
    if (key === 'open') {
      return (input: Parameters<typeof base.open>[0], options?: object) => {
        const opening = openSynced(input, options);
        opening.then((h) => { if ('id' in input && input.id) handles.set(input.id, h); }, () => {});
        return opening;
      };
    }
    const value = Reflect.get(target, key, target);
    return typeof value === 'function' ? value.bind(target) : value;
  },
});

export const handleOf = (fileId: string) => handles.get(fileId);

/** 저장하거나 받은 주석을 읽는다. 읽을 수 없는 기록이 섞여 있으면 그것만 빼서, 하나 때문에 나머지가 막히지 않게 한다. */
export async function readSnapshot(text: string) {
  try { return await parseSyncSnapshot(text); } catch (e) {
    const all = JSON.parse(text) as { records: unknown[] }, good: unknown[] = [];
    for (const r of all.records) try { await parseSyncSnapshot(JSON.stringify({ ...all, records: [r] })); good.push(r); } catch { console.warn('읽을 수 없는 주석 하나를 건너뜁니다.', r); }
    if (good.length === all.records.length) throw e;
    return parseSyncSnapshot(JSON.stringify({ ...all, records: good }));
  }
}

/** 저장해 둔 주석을 되살리고, 그 뒤의 변경을 저장한다. 멈추는 함수를 돌려준다. */
export async function keepAnnotations(fileId: string): Promise<() => Promise<void>> {
  const doc = handles.get(fileId);
  if (!doc) throw new Error('열리지 않은 문서입니다.');
  const saved = await db.anno.get(fileId);
  if (saved) await doc.sync.apply(await readSnapshot(saved.snapshot));
  // 바뀔 때마다 바로 저장한다. 저장 중에 또 바뀌면 끝난 뒤 한 번 더 저장한다.
  let dirty = false, running: Promise<void> | null = null;
  const save = async () => {
    while (dirty) {
      dirty = false;
      const snapshot = stringifySyncSnapshot(await doc.sync.snapshot());
      await db.anno.put({ id: fileId, snapshot, updatedAt: Date.now() });
    }
  };
  const stop = doc.sync.onChange(() => {
    dirty = true;
    running ??= save().catch((e) => console.error('주석을 저장하지 못했습니다.', e)).finally(() => { running = null; });
  });
  return async () => { stop(); await running; };
}

type Snapshot = Parameters<typeof charRangeForTextOffsets>[0];
type Layout = Awaited<ReturnType<ReturnType<Handle['page']>['text']['layout']>>;

/** 글자열의 한 줄이 놓인 자리. 엔진은 그림 옆의 제목처럼 떨어진 글을 한 줄로 읽기도 해서, 그런 줄은 나눈다. */
function boxesOf(line: string, start: number, snapshot: Snapshot, layout: Layout): PageText['lines'] {
  const spot = (offset: number) => charRangeForTextOffsets(snapshot, { start: offset, count: 1 }).start;
  const quad = (at: number) => { const q = layout.charQuad(spot(start + at)); return q && { x: Math.min(q.upperLeft.x, q.lowerLeft.x), y: Math.min(q.upperLeft.y, q.lowerLeft.y, q.upperRight.y), h: Math.abs(q.lowerLeft.y - q.upperLeft.y) || Math.abs(q.upperRight.x - q.upperLeft.x) }; };
  const boxes = layout.segments(charRangeForTextOffsets(snapshot, { start, count: line.length })).map((x) => x.rect);
  // 글씨 크기는 글자 몇 개의 가운데 값으로 본다. 첨자나 글머리표가 섞여도 흔들리지 않는다. 작은 대문자로 쓴 제목은 단어 첫 글자의 크기를 따른다.
  const letters = [...line.matchAll(/\p{L}/gu)].map((m) => m.index), step = Math.max(1, Math.floor(letters.length / 9));
  const caps = (line.match(/\p{Ll}|[가-힣]/gu)?.length ?? 0) < 0.3 * letters.length;
  const picked = caps ? [...line.matchAll(/(?<!\p{L})\p{L}/gu)].map((m) => m.index) : letters.filter((_, k) => k % step === 0);
  const tall = picked.map((k) => quad(k)?.h ?? 0).filter(Boolean).sort((a, b) => a - b);
  const h = (caps ? tall[tall.length - 1] : tall[tall.length >> 1]) || Math.max(0, ...boxes.map((b) => b.height));
  const seen: { x: number; y: number; w: number }[] = [];
  for (const b of boxes) {
    const v = seen[seen.length - 1];
    // 제곱근이나 첨자는 높이가 달라도 오른쪽으로 이어지면 같은 줄이다
    if (v && (Math.abs(b.y - v.y) < 0.9 * h || (Math.abs(b.y - v.y) < 1.5 * h && b.x >= v.x + v.w - 3 && b.x - v.x - v.w < 2 * h))) { const right = Math.max(v.x + v.w, b.x + b.width); v.y = b.width > v.w ? b.y : v.y; v.x = Math.min(v.x, b.x); v.w = right - v.x; } else seen.push({ x: b.x, y: b.y, w: b.width });
  }
  if (seen.length > 1) for (const m of line.matchAll(/\s+/g)) {
    const a = quad(m.index - 1), b = quad(m.index + m[0].length);
    if (a && b && Math.abs(a.y - b.y) > 1.5 * h) return [...boxesOf(line.slice(0, m.index), start, snapshot, layout), ...boxesOf(line.slice(m.index + m[0].length), start + m.index + m[0].length, snapshot, layout)];
  }
  // LaTeX은 문단 앞 굵은 소제목 뒤를 글자 하나 폭만큼 띄운다. 양쪽을 맞추느라 고르게 벌어진 줄과 구별하려고 다른 빈칸과 견준다.
  let lead: number | undefined;
  if (/^[\p{Lu}\d가-힣]/u.test(line)) {
    const gaps = [...line.slice(0, 160).matchAll(/\s+/g)].flatMap((m) => {
      const a = layout.charQuad(spot(start + m.index - 1)), next = m.index + m[0].length, b = next < line.length ? layout.charQuad(spot(start + next)) : null;
      return a && b && Math.abs(a.upperRight.y - b.upperLeft.y) < 0.3 * h ? [{ at: m.index, next, w: b.upperLeft.x - a.upperRight.x }] : [];
    });
    const usual = gaps.map((g) => g.w).sort((a, b) => a - b)[gaps.length >> 1] ?? 0, wide = gaps.find((g) => g.w > 0.85 * h);
    if (wide && wide.at > 3 && wide.at < 110 && gaps.length > 2 && wide.w > 1.8 * usual && /\p{L}{3}/u.test(line.slice(0, wide.at))) lead = start + wide.next;
  }
  // 하이픈으로 갈라진 단어는 이어져 나오므로 한 줄이 두 줄, 때로는 두 단에 걸친다
  const none = { x: 0, y: 0, w: 0 };
  return [{ start, end: start + line.length, ...(seen[0] ?? none), h: seen.length ? h : 0, tail: seen[seen.length - 1] ?? none, ...(lead ? { lead } : {}) }];
}

/** 화면 없이 문서를 잠깐 열어 쪽마다 글과 줄의 자리를 읽는다. */
export async function readPages(bytes: ArrayBuffer): Promise<{ pages: PageText[]; title: string | null; author: string | null; cover: Blob | null }> {
  const doc = await base.open({ kind: 'bytes', bytes: bytes.slice(0) });
  try {
    const { pages } = await doc.pages.list();
    const texts: PageText[] = [];
    const read = await Promise.all(pages.map((p) => { const source = doc.page(p.ref).text; return Promise.all([source.get(), source.layout()]); }));
    const clean = unpage(unnumber(read.map(([t]) => t.text)));
    for (const [i, p] of pages.entries()) {
      const [snapshot, layout] = read[i];
      const lines: PageText['lines'] = [];
      let start = 0;
      for (const raw of clean[i].split('\n')) {
        const line = raw.trim();
        if (line) lines.push(...boxesOf(line, start + raw.indexOf(line), snapshot, layout));
        start += raw.length + 1;
      }
      texts.push({ text: clean[i], width: p.size.width, height: p.size.height, lines });
    }
    const meta = await doc.metadata.get().catch(() => null) as { title?: string | null; author?: string | null } | null;
    const cover = pages.length ? await doc.page(pages[0].ref).render.image({ viewport: { kind: 'width', width: 176 } }).then((i) => i.blob()).catch(() => null) : null;
    return { pages: texts, title: meta?.title ?? null, author: meta?.author ?? null, cover };
  } finally { await doc.close(); }
}

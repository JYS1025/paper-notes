import { charRangeForTextOffsets } from '@embedpdf/engine';
import { handleOf } from './engine';
import { flow, type Piece } from '../lib/sentences';

export type Rect = { x: number; y: number; width: number; height: number };
type Quad = Record<'upperLeft' | 'upperRight' | 'lowerLeft' | 'lowerRight', { x: number; y: number }>;

type Handle = NonNullable<ReturnType<typeof handleOf>>;
const loadPage = async (doc: Handle, index: number) => {
  const { pages } = await doc.pages.list();
  const ref = pages[index].ref;
  const text = doc.page(ref).text;
  const [snapshot, layout] = await Promise.all([text.get(), text.layout()]);
  return { ref, snapshot, layout };
};
const cache = new WeakMap<object, Map<number, ReturnType<typeof loadPage>>>();

export function pageText(fileId: string, index: number) {
  const doc = handleOf(fileId);
  if (!doc) return null;
  const pages = cache.get(doc) ?? new Map();
  cache.set(doc, pages);
  if (!pages.has(index)) pages.set(index, loadPage(doc, index));
  return pages.get(index) as ReturnType<typeof loadPage>;
}

/** 문장(또는 그 조각)이 놓인 줄마다의 상자 */
export async function sentenceRects(fileId: string, s: Piece): Promise<{ page: Awaited<ReturnType<typeof loadPage>>['ref']; rects: Rect[] } | null> {
  const p = await pageText(fileId, s.page);
  if (!p) return null;
  const range = charRangeForTextOffsets(p.snapshot, { start: s.start, count: s.end - s.start });
  return { page: p.ref, rects: p.layout.segments(range).map((x) => x.rect) };
}

/** 엔진의 글자 번호를 글자열 위치로 바꾼다. 줄바꿈과 하이픈 때문에 둘이 다르다. */
export function toOffset(p: Awaited<ReturnType<typeof loadPage>>, char: number): number {
  let a = 0, b = p.snapshot.text.length;
  while (a < b) {
    const mid = (a + b) >> 1;
    if (charRangeForTextOffsets(p.snapshot, { start: 0, count: mid + 1 }).count <= char) a = mid + 1; else b = mid;
  }
  return a;
}

/** 형광펜이 덮은 글자를 찾아 쪽 글자열에서의 위치와 글로 돌려준다. */
export async function textUnderQuads(fileId: string, index: number, quads: Quad[]) {
  const p = await pageText(fileId, index);
  if (!p || !quads.length) return null;
  let lo = Infinity, hi = -1;
  for (const q of quads) {
    const xs = [q.upperLeft.x, q.upperRight.x, q.lowerLeft.x, q.lowerRight.x], ys = [q.upperLeft.y, q.upperRight.y, q.lowerLeft.y, q.lowerRight.y];
    const x0 = Math.min(...xs), x1 = Math.max(...xs), y = (Math.min(...ys) + Math.max(...ys)) / 2;
    const a = p.layout.charAt({ x: x0 + 1, y }), b = p.layout.charAt({ x: x1 - 1, y });
    if (a !== null) { lo = Math.min(lo, a); hi = Math.max(hi, a); }
    if (b !== null) { lo = Math.min(lo, b); hi = Math.max(hi, b); }
  }
  if (hi < 0) return null;
  const start = toOffset(p, lo), end = toOffset(p, hi) + 1;
  return { start, end, quote: flow(p.snapshot.text.slice(start, end)) };
}

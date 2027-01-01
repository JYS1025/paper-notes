import type { Sentence } from './sentences.ts';

/** 원문과 번역 문장의 짝. 한 문장이 둘로 나뉠 수 있어 양쪽 모두 목록이다. */
export type Pair = { en: number[]; ko: number[]; sure: boolean };

export const norm = (s: string) => s.normalize('NFKC').toLowerCase().replace(/[\s\p{P}\p{S}]+/gu, '');

/** 번역해도 그대로 남는 것들: 숫자, 약어, 고유명사, 인용 */
export function anchors(text: string): Set<string> {
  const found = text.normalize('NFKC').match(/\d+(?:[.,]\d+)*(?:%|[BMK](?![A-Za-z]))?|[A-Za-z][A-Za-z0-9-]*[A-Z0-9][A-Za-z0-9-]*|\b[A-Z]{2,}\b/g) ?? [];
  return new Set(found.map((t) => t.toLowerCase().replace(/,/g, '')));
}

const clues = (s: { text: string; aside?: string }[], body: boolean) => anchors(s.filter((x) => !body || x.aside !== 'ref').map((x) => x.text).join('\n'));
/**
 * 두 글이 한 논문의 원문과 번역일 가능성. 번역해도 그대로 남는 숫자, 약어, 이름이 서로의 글에 얼마나 있는지를 양쪽에서 잰다.
 * 한쪽만 재면 짧은 글이 그것을 다룬 긴 논문에 통째로 들어맞는다. Mac 앱의 Align.swift와 같은 규칙이다.
 */
export function likeness(a: { text: string; aside?: string }[], b: { text: string; aside?: string }[], sameNumber = false): { same: boolean; sure: boolean; score: number } {
  // 번역본은 참고문헌을 빼기도 하므로, 찾을 때는 본문의 것만 찾는다
  const x = clues(a, true), y = clues(b, true);
  if (Math.min(x.size, y.size) < 6) return { same: false, sure: false, score: 0 };
  const part = (own: Set<string>, all: Set<string>) => { let n = 0; for (const k of own) if (all.has(k)) n++; return n / own.size; };
  const p = part(x, clues(b, false)), q = part(y, clues(a, false)), low = Math.min(p, q), high = Math.max(p, q);
  // 번호는 거들기만 한다. 번역본에는 표지의 번호가 없어서 글 속에서 인용한 남의 번호가 잡힐 때가 많다.
  return { same: (high >= 0.7 && low >= 0.3) || (sameNumber && high >= 0.5 && low >= 0.2), sure: high >= 0.8 && low >= 0.55, score: low + high + (sameNumber ? 0.1 : 0) };
}

const sectionNo = (s: string) => s.match(/^(?:[IVX]{1,5}(?=\.\s)|(?:\d{1,2}|[A-Z])(?:\.\d{1,2}){0,3})(?![A-Za-z])/)?.[0] ?? '';
/** 그림과 표의 번호: "Figure 3"과 "그림 3"을 같게 본다 */
const label = (s: string) => { const m = s.match(/^(fig\w*\.?|table|algorithm|그림|표|알고리즘)\s*([A-Z]?\.?[\dIVX]+)/i); return m ? (/^(fig|그)/i.test(m[1]) ? 'f' : /^(t|표)/i.test(m[1]) ? 't' : 'a') + m[2] : ''; };

function cost(en: Sentence[], ko: Sentence[], ratio: number): number {
  const a = en.map((s) => s.text).join(' '), b = ko.map((s) => s.text).join(' ');
  const la = Math.max(1, a.length * ratio), lb = Math.max(1, b.length);
  let c = Math.abs(Math.log(lb / la)) * 1.6;
  const x = anchors(a), y = anchors(b);
  if (x.size || y.size) {
    let hit = 0;
    for (const t of x) if (y.has(t)) hit++;
    const miss = x.size + y.size - 2 * hit;
    c += miss * 0.35 - hit * 1.1;
  }
  const sa = sectionNo(en[0].section), sb = sectionNo(ko[0].section);
  if (sa && sb && sa !== sb) c += 4;
  // 절이 바뀌는 자리를 넘어 묶지 않는다
  if (en[0].section !== en[en.length - 1].section || ko[0].section !== ko[ko.length - 1].section) c += 3;
  return c + (en.length + ko.length - 2) * 0.55;
}

/** 본문은 본문끼리, 그림 설명은 같은 번호끼리, 각주와 참고문헌은 그것끼리 맞춘다. 번역본에서 그림 자리가 바뀌어도 본문의 짝이 밀리지 않는다. */
export function align(en: Sentence[], ko: Sentence[]): Pair[] {
  const captions = (list: Sentence[]) => {
    const by = new Map<string, Sentence[]>();
    let at = '';
    for (const s of list) if (s.aside === 'caption') { at = label(s.text) || at; by.set(at, [...(by.get(at) ?? []), s]); }
    return by;
  };
  const a = captions(en), b = captions(ko);
  const only = (list: Sentence[], kind?: string) => list.filter((s) => s.aside === kind);
  return [
    ...sequence(only(en), only(ko)), ...[...a].flatMap(([k, l]) => sequence(l, b.get(k) ?? [])),
    ...sequence(only(en, 'note'), only(ko, 'note')), ...sequence(only(en, 'ref'), only(ko, 'ref')),
  ].sort((p, q) => p.en[0] - q.en[0]);
}

/** 순서를 지키면서 길이, 숫자와 약어, 절 번호가 가장 잘 맞는 짝을 찾는다. */
function sequence(en: Sentence[], ko: Sentence[]): Pair[] {
  if (!en.length || !ko.length) return [];
  const chars = (l: Sentence[]) => l.reduce((n, s) => n + s.text.length, 0);
  const ratio = chars(ko) / chars(en);
  const N = en.length, M = ko.length, SKIP = 2.6;
  const moves = [[1, 1], [1, 2], [2, 1], [1, 3], [2, 2]] as const;
  // 대각선 주변만 보아 긴 논문에서도 빠르게 끝낸다
  const band = Math.max(40, Math.ceil(Math.abs(N - M) * 1.5) + 25);
  const at = (i: number, j: number) => i * (M + 1) + j;
  const best = new Float64Array((N + 1) * (M + 1)).fill(Infinity);
  const from = new Int8Array((N + 1) * (M + 1)).fill(-1);
  best[0] = 0;
  for (let i = 0; i <= N; i++) {
    const mid = Math.round((i * M) / N);
    for (let j = Math.max(0, mid - band); j <= Math.min(M, mid + band); j++) {
      const here = best[at(i, j)];
      if (here === Infinity) continue;
      const go = (di: number, dj: number, c: number, m: number) => {
        const k = at(i + di, j + dj);
        if (here + c < best[k]) { best[k] = here + c; from[k] = m; }
      };
      moves.forEach(([di, dj], m) => {
        if (i + di <= N && j + dj <= M) go(di, dj, cost(en.slice(i, i + di), ko.slice(j, j + dj), ratio), m);
      });
      if (i < N) go(1, 0, SKIP, 5);
      if (j < M) go(0, 1, SKIP, 6);
    }
  }
  const out: Pair[] = [];
  let i = N, j = M;
  while (i > 0 || j > 0) {
    const m = from[at(i, j)];
    if (m < 0) break;
    const [di, dj] = m === 5 ? [1, 0] : m === 6 ? [0, 1] : moves[m];
    if (m < 5) {
      const a = en.slice(i - di, i), b = ko.slice(j - dj, j);
      out.push({ en: a.map((s) => s.n), ko: b.map((s) => s.n), sure: cost(a, b, ratio) < 0.9 });
    }
    i -= di; j -= dj;
  }
  return out.reverse();
}

export type PairFile = { pairs: { en: string[]; ko: string[]; sure?: boolean }[] };

/** 번역 세션이 만든 pairs.json을 문장 번호로 바꾼다. 띄어쓰기와 문장부호 차이는 무시한다. */
export function pairsFromFile(file: PairFile, en: Sentence[], ko: Sentence[]): { pairs: Pair[]; missing: number } {
  const locate = (list: Sentence[]) => {
    const text = list.map((s) => norm(s.text));
    let cursor = 0;
    return (want: string): number[] => {
      const w = norm(want);
      if (w.length < 2) return [];
      for (let step = 0; step < text.length; step++) {
        const i = (cursor + step) % text.length;
        if (!text[i]) continue;
        if (text[i] === w || text[i].includes(w)) { cursor = i; return [list[i].n]; }
        if (w.startsWith(text[i]) && text[i].length > 6) {
          const hit = [i];
          let acc = text[i];
          for (let k = i + 1; k < text.length && w.startsWith(acc + text[k]); k++) { acc += text[k]; hit.push(k); }
          if (acc.length >= w.length * 0.8) { cursor = hit[hit.length - 1]; return hit.map((k) => list[k].n); }
        }
      }
      return [];
    };
  };
  const inEn = locate(en), inKo = locate(ko);
  const pairs: Pair[] = [];
  let missing = 0;
  for (const p of file.pairs) {
    const a = [...new Set(p.en.flatMap(inEn))], b = [...new Set(p.ko.flatMap(inKo))];
    if (a.length && b.length) pairs.push({ en: a, ko: b, sure: p.sure !== false });
    else missing++;
  }
  return { pairs, missing };
}

export function counterpart(pairs: Pair[], lang: 'en' | 'ko', n: number): { ids: number[]; sure: boolean } | null {
  const p = pairs.find((q) => q[lang].includes(n));
  return p ? { ids: p[lang === 'en' ? 'ko' : 'en'], sure: p.sure } : null;
}

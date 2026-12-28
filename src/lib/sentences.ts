import { ended, readLayout, type Aside, type Head, type PageText, type Row } from './layout.ts';
import { flow, wordsOf } from './text.ts';
export { flow, isHeading, wordsOf, type Words } from './text.ts';

export type Piece = { page: number; start: number; end: number };
export type Sentence = Piece & {
  /** 파일 안에서의 순서. 짝과 근거 번호에 쓴다. */
  n: number;
  text: string;
  /** 이 문장이 속한 절 제목 */
  section: string;
  /** 그림이나 쪽을 건너 이어지는 나머지 조각 */
  more?: Piece[];
  /** 본문이 아닌 글 */
  aside?: Aside;
};
export const pieces = (s: Sentence): Piece[] => [s, ...(s.more ?? [])];

/** 문장을 나누는 규칙이 바뀌면 올린다. 저장된 논문은 앱을 켤 때 다시 읽는다. */
export const TEXT_VERSION = 3;

const ABBR = /(?:\b(?:et al|e\.g|i\.e|cf|vs|etc|resp|approx|Fig|Figs|Eq|Eqs|Sec|Secs|Tab|Ref|Refs|App|Alg|Thm|Def|Dr|Prof|Mr|Ms|St|No|Vol|pp|al|w\.r\.t|a\.k\.a|i\.i\.d)|\b[A-Z])\.$/;

/** "Fig. 1."은 뒤의 설명과 한 문장으로 둔다 */
const LABEL = /^\s*(?:fig(?:ure|\.)?|table|algorithm|listing|그림|표|알고리즘)\s*[A-Z]?\.?[\dIVX]+\.$/i;

/** "Appendix A. While …"처럼 대문자 하나로 끝나는 문장. 이름 머리글자("J. Smith")와 구별한다. */
const STARTER = /^\s+(?:The|This|These|That|Those|We|It|Its|In|While|However|For|As|When|Our|To|If|On|An?|Since|Then|There|Note|Here|Thus|Each|Both|And|But|By|With|From|Finally|Moreover|Although|After|One|All|They|At|Under|Therefore|Furthermore|Additionally|Similarly)\s/;

/** 문장이 끝나는 자리들 */
function stops(text: string): number[] {
  const out: number[] = [];
  let from = 0;
  for (let i = 0; i < text.length; i++) {
    if (!/[.!?。]/.test(text[i])) continue;
    let j = i + 1;
    while (j < text.length && /["'”’)\]]/.test(text[j])) j++;
    // 문장 끝에 붙은 각주 번호
    const mark = /[a-z가-힣)\]]/.test(text[i - 1] ?? '') ? text.slice(j).match(/^\d{1,2}(?=\s)/)?.[0].length ?? 0 : 0;
    j += mark;
    // 마침표 뒤에 빈칸이 빠진 자리 ("updates.A simple")
    const tight = text[i] === '.' && j === i + 1 && /\p{Ll}{3}$/u.test(text.slice(Math.max(0, i - 3), i)) && /^[A-Z][a-z]*\s\p{Ll}/u.test(text.slice(j, j + 16));
    if (j < text.length && !/\s/.test(text[j]) && !tight) continue;
    // "1. First"의 번호와 그림 이름은 뒤의 문장에 붙여 둔다
    if (LABEL.test(text.slice(from, j)) || /^\s*\d{1,2}\.$/.test(text.slice(from, j))) continue;
    const short = text[i] === '.' && ABBR.test(text.slice(Math.max(from, i - 12), i + 1));
    if (short && !(/(?:^|[\s∂∆(])[A-Z]\.$/.test(text.slice(Math.max(from, i - 2), i + 1)) && STARTER.test(text.slice(j, j + 16)))) continue;
    const next = text.slice(j).match(/^\s*(\S)/)?.[1];
    if (next && /[a-z,;)]/.test(next)) continue;
    out.push(j); from = j; i = j - 1;
  }
  return out;
}

/** 본문에서 찾은 절 제목. PDF에 목차가 없을 때 사이드바에 쓴다. */
export type Section = Omit<Head, 'start'>;
export type Document = { sentences: Sentence[]; sections: Section[]; title: string };

export function readDocument(input: (string | PageText)[]): Document {
  const pages = input.map((p): PageText => {
    if (typeof p !== 'string') return p;
    let at = 0;
    return { text: p, width: 0, height: 0, lines: p.split('\n').flatMap((l) => { const start = at; at += l.length + 1; return l.trim() ? [{ start, end: start + l.length, x: 0, y: 0, w: 0, h: 0, tail: { x: 0, y: 0, w: 0 } }] : []; }) };
  });
  const words = wordsOf(pages.map((p) => p.text)), { rows, title, heads } = readLayout(pages, words), korean = /[가-힣]{2}.*[가-힣]{2}/.test(pages.map((p) => p.text).join(' ').slice(0, 3000));
  const found: Omit<Sentence, 'n'>[] = [];

  /** 이어지는 줄들을 문장으로 나누고, 문장마다 원래 글자열의 자리를 남긴다. */
  const cut = (list: { row: Row; text: string }[], aside?: Aside, whole = false) => {
    if (!list.length) return;
    let joined = '';
    const at = list.map(({ text }, i) => {
      const a = joined.length;
      // 단이나 쪽이 바뀌며 갈라진 단어: 같은 길이의 잇는 표시로 바꾸면 flow가 붙인다
      joined += (/\p{L}-$/u.test(text) && /^\p{Ll}/u.test(list[i + 1]?.text ?? '') ? text.slice(0, -1) + '\u00ad' : text) + '\n';
      return a;
    });
    const ends = whole ? [] : stops(joined);
    let a = 0;
    for (const b of [...ends, joined.length]) {
      let s = a, e = b;
      a = b;
      while (s < e && /\s/.test(joined[s])) s++;
      while (e > s && /\s/.test(joined[e - 1])) e--;
      if (e - s < 2) continue;
      const parts: Piece[] = [];
      list.forEach(({ row, text }, i) => {
        const lo = Math.max(s, at[i]), hi = Math.min(e, at[i] + text.length);
        if (lo >= hi) return;
        // 수식은 글 대신 번호를 보여 주므로 줄 전체를 자리로 쓴다
        const own = text === row.text, p = { page: row.page, start: own ? row.start + lo - at[i] : row.start, end: own ? row.start + hi - at[i] : row.end }, last = parts[parts.length - 1];
        if (last && last.page === p.page && p.start >= last.end && !pages[p.page].text.slice(last.end, p.start).trim()) last.end = p.end; else parts.push(p);
      });
      const text = flow(aside === 'note' ? joined.slice(s, e).replace(/^(?:\d{1,2}|[*∗†‡§¶♯]+)\s*(?=[\p{Lu}가-힣“"]|https?:)/u, '') : joined.slice(s, e), words);
      if (parts.length && text.length > 1) found.push({ ...parts[0], text, section: list[0].row.section, ...(parts.length > 1 ? { more: parts.slice(1) } : {}), ...(aside ? { aside } : {}) });
    }
  };

  let body: { row: Row; text: string }[] = [], side: Row[] = [];
  const flushBody = () => { cut(body); body = []; };
  const flushSide = () => { if (side.length) { const aside = side[0].role as Aside; if (aside === 'ref') entries(side).forEach((g) => cut(g.map((row) => ({ row, text: row.text })), 'ref', true)); else cut(side.map((row) => ({ row, text: row.text })), aside, aside === 'float'); } side = []; };
  rows.forEach((row, i) => {
    if (row.role === 'skip' || row.role === 'front') return;
    if (row.role === 'head') { flushSide(); flushBody(); return; }
    if (row.role === 'math') {
      if (!row.cut) return;
      let k = i;
      while (rows[k + 1]?.role === 'math' && !rows[k + 1].cut) k++;
      const run = rows.slice(i, k + 1), all = run.map((r) => r.text).join(' '), no = all.match(/\((\d{1,3}[a-z]?|[A-Z]\.?\d{1,2})\)/g)?.pop()?.slice(1, -1);
      const box = { ...row, end: run[run.length - 1].end };
      body.push({ row: box, text: `[${korean ? '식' : 'Eq.'}${no ? ` ${no}` : ''}]${/\.\s*(?:\([\w.]+\))?\s*$/.test(all) ? '.' : ''}` });
      return;
    }
    if (row.role === 'body') { flushSide(); if (row.cut) flushBody(); body.push({ row, text: row.text }); return; }
    if (side.length && (row.cut || side[0].role !== row.role)) flushSide();
    side.push(row);
  });
  flushSide(); flushBody();
  const order = found.sort((a, b) => a.page - b.page || a.start - b.start);
  return { sentences: order.map((s, n) => ({ ...s, n })), sections: heads.map(({ start: _, ...h }) => h), title };
}

export const splitDocument = (pages: (string | PageText)[]): Sentence[] => readDocument(pages).sentences;

/** 참고문헌을 항목마다 묶는다: 번호가 있으면 번호로, 없으면 내어쓰기로 */
function entries(rows: Row[]): Row[][] {
  const mark = /^\s*(?:\[[^\]\s]{1,14}\]|\d{1,3}\.\s)/, numbered = rows.filter((r) => mark.test(r.text)).length >= Math.max(1, rows.length / 12);
  const lefts = new Map<string, number>();
  // 단마다 가장 왼쪽 자리를 찾는다
  const column = (r: Row) => `${r.page}:${Math.round(r.x / 120)}`;
  for (const r of rows) lefts.set(column(r), Math.min(lefts.get(column(r)) ?? Infinity, r.x));
  const hanging = rows.some((r) => r.x - lefts.get(column(r))! > 5);
  const out: Row[][] = [];
  rows.forEach((r, i) => {
    const fresh = numbered ? mark.test(r.text) : hanging ? r.x - lefts.get(column(r))! <= 3 : ended(rows[i - 1]?.text ?? '.');
    if (fresh || !out.length) out.push([r]); else out[out.length - 1].push(r);
  });
  return out;
}

/** 표시한 범위가 걸친 문장들 */
export const sentencesIn = (list: Sentence[], page: number, start: number, end: number) =>
  list.filter((s) => pieces(s).some((p) => p.page === page && p.start < end && p.end > start));

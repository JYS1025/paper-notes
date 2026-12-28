import { flow, isHeading, type Words } from './text.ts';

/** 쪽의 글자열과 줄마다의 자리. 자리는 PDF 점 단위이고 y는 위에서부터 잰다. */
export type LineBox = { start: number; end: number; x: number; y: number; w: number; h: number; /** 하이픈으로 이어진 줄은 두 줄에 걸친다. 그 마지막 줄의 자리 */ tail: { x: number; y: number; w: number }; /** 문단 앞의 굵은 소제목이 끝나는 자리. 뒤의 빈칸이 넓어서 알 수 있다. */ lead?: number };
export type PageText = { text: string; width: number; height: number; lines: LineBox[] };

/** 본문의 흐름에 끼지 않는 글. 그림과 표의 설명, 각주, 참고문헌, 표와 그림 안의 글자 */
export type Aside = 'caption' | 'note' | 'ref' | 'float';
export type Role = 'body' | 'head' | 'math' | 'front' | 'skip' | Aside;
export type Row = LineBox & { page: number; text: string; role: Role; section: string; /** 여기서 새 덩어리가 시작한다 */ cut: boolean };
/** 절 제목. depth는 0부터 */
export type Head = { title: string; depth: number; page: number; y: number; start: number };
export type Layout = { rows: Row[]; title: string; heads: Head[] };

const MATH = /[=≤≥≈≡≪≫∈∉⊂⊆∪∩∑∏∫√∞→←↦∇∂×⊙⊗⊤∥‖|<>+∼∝α-ωΓΔΘΛΣΦΨΩ\u{1d400}-\u{1d7ff}]/u;
const FUNC = /^(?:min|max|log|exp|arg|lim|sup|inf|sin|cos|tanh|softmax|det|diag|tr|if|otherwise|argmin|argmax|s\.t\.)[,.]?$/;
const CAPTION = /^(?:fig(?:ure|\.)?|table|algorithm|listing|그림|표|알고리즘)\s*(?:[A-Z]?\.?\d+|[IVX]+)\s*(?:[.:|]|$)/i;
const NOTE = /^(?:\d{1,2}|[*∗†‡§¶♯]+)\s*[\p{L}(“"]/u;
const ABSTRACT = /^(abstract|초록|요약|index terms|keywords|key words|핵심어|주제어)\s*(?:[—–:.-]+\s*(?=\S)|$)/i;
export const REFS = /^(?:(?:\d{1,2}|[IVX]+)\.?\s+)?(?:references|bibliography|literature cited|참고\s?문헌)$/i;
const RUNIN = /^((?:\d{1,2}|[A-Z])(?:\.\d{1,2})+\.?\s+[A-Z가-힣][^.]{2,70})\.\s+(?=\S)/;
const BULLET = /^(?:[•◦▪‣∙]|\(?(?:\d{1,2}|[a-z]|[ivx]{1,4})\)|\d{1,2}\.)\s/;
export const ended = (t: string) => /[.!?:。][)\]”"’']*(?:\d{1,2})?$/.test(t.trimEnd());

/** 문장을 이루는 낱말의 비율. 표와 수식, 그림 속 글자는 낮다. */
function words(text: string): { all: number; good: number } {
  const list = text.split(/\s+/).filter(Boolean);
  return { all: list.length, good: list.filter((w) => (/^[("“‘'[]*[a-z]+(?:[-'’/][a-z]+)*[)\]"”’'.,;:!?]*\d{0,2}$/.test(w) && w.length > 1 && !FUNC.test(w)) || /[가-힣]{2,}|[가-힣]$/.test(w)).length };
}
/** 숫자가 줄줄이 있는 표의 줄 */
const figures = (text: string) => { const list = text.split(/\s+/).filter(Boolean), n = list.filter((w) => /^[(+±−–-]*\d[\d.,%×]*[)a-z%*†‡]*(?:±[\d.]+)?$/.test(w)).length; return n >= 4 && n / list.length >= 0.35; };
const prose = (text: string) => { const { all, good } = words(text); return all >= 5 ? good / all >= 0.45 : all >= 3 && good / all >= 0.6; };

/** 절 번호가 차례대로 오는지 본다. 그림이나 표 안의 "2 OOD: 3" 같은 글을 제목으로 보지 않기 위해서다. */
function numbering(roman: boolean) {
  const value = (s: string) => (/^\d/.test(s) ? Number(s) : s.charCodeAt(0) - 64), rom = (s: string) => [...s].reduce((n, c, i, a) => { const v = { I: 1, V: 5, X: 10 }[c]!, w = { I: 1, V: 5, X: 10 }[a[i + 1]] ?? 0; return n + (v < w ? -v : v); }, 0);
  let top = 0, letter = 0, sub: number[] = [], inLetters = false;
  const next = (n: number, was: number, slack = 2) => n > was && n <= was + slack;
  /** 맞는 번호면 깊이를, 아니면 null을 준다. */
  return (title: string, appendix: boolean): number | null => {
    const r = roman && title.match(/^([IVX]{1,5})\.\s/);
    if (r && next(rom(r[1]), top)) { top = rom(r[1]); letter = 0; return 0; }
    const m = title.match(/^(\d{1,2}|[A-Z])((?:\.\d{1,2})*)\.?\s/);
    if (!m) return null;
    const n = value(m[1]), isLetter = /^[A-Z]/.test(m[1]), rest = m[2].split('.').slice(1).map(Number);
    if (roman && isLetter) { if (rest.length || !next(n, letter)) return null; letter = n; return 1; }
    if (isLetter && !appendix) return null;
    if (!rest.length) {
      if (!next(n, isLetter ? letter : top)) return null;
      if (isLetter) letter = n; else top = n;
      inLetters = isLetter; sub = []; return 0;
    }
    const was = isLetter ? letter : top, same = n === was && inLetters === isLetter;
    if (!same && !next(n, was, 1)) return null;
    const before = same ? sub : [];
    for (let i = 0; i < rest.length; i++) { const p = before[i] ?? 0; if (rest[i] === p && i < rest.length - 1) continue; if (!next(rest[i], p, 3)) return null; break; }
    if (isLetter) letter = n; else top = n;
    inLetters = isLetter; sub = rest; return rest.length;
  };
}

function median(list: [value: number, weight: number][]): number {
  const s = [...list].sort((a, b) => a[0] - b[0]), half = s.reduce((n, x) => n + x[1], 0) / 2;
  let sum = 0;
  for (const [v, w] of s) { sum += w; if (sum >= half) return v; }
  return 0;
}
const sameLine = (a: LineBox, b: LineBox) => Math.abs(a.tail.y + a.h / 2 - b.y - b.h / 2) < 0.75 * Math.max(a.h, b.h);

/** 첨자 때문에 잘린 줄을 다시 잇는다. */
function join(page: PageText, index: number): Row[] {
  const out: Row[] = [];
  for (const l of page.lines) {
    const last = out[out.length - 1], text = page.text.slice(l.start, l.end);
    // 분수의 분모나 겹친 첨자는 앞 글자 바로 아래에 놓인다
    if (last && l.h && l.h < 0.85 * last.h && l.w < 3 * last.h && Math.abs(l.y - last.tail.y) < 1.2 * last.h && l.x >= last.tail.x + last.tail.w - l.w - 6 && l.x - last.tail.x - last.tail.w < last.h) {
      const wider = Math.max(last.tail.w, l.x + l.w - last.tail.x);
      if (last.tail.y === last.y) last.w = wider;
      Object.assign(last, { end: l.end, text: page.text.slice(last.start, l.end), tail: { ...last.tail, w: wider } });
    } else if (last && l.h && sameLine(last, l) && l.x >= last.tail.x + last.tail.w - 3 && l.x - last.tail.x - last.tail.w < 1.2 * Math.max(l.h, last.h)) {
      const big = l.end - l.start > last.end - last.start ? l : last, single = last.tail.y === last.y, y = big === l && single ? l.y : last.y;
      const w = single ? l.x + l.w - last.x : last.w, tail = l.tail.y === l.y ? { x: last.tail.x, y: big === l ? l.y : last.tail.y, w: l.x + l.w - last.tail.x } : l.tail;
      Object.assign(last, { end: l.end, text: page.text.slice(last.start, l.end), h: big.h, y, w, tail: single && l.tail.y === l.y ? { ...tail, y } : tail });
    } else out.push({ ...l, page: index, text, role: 'body', section: '', cut: false });
  }
  return out;
}

/** 모든 쪽에 되풀이되는 머리글과 바닥글, 쪽 번호, 줄 번호를 뺀다. */
function furniture(rows: Row[], pages: PageText[], left: number) {
  const seen = new Map<string, Set<number>>(), key = (r: Row) => r.text.replace(/\d+/g, '#').replace(/\s+/g, ' ').trim();
  const edge = (r: Row) => r.y + r.h < pages[r.page].height * 0.11 || r.y > pages[r.page].height * 0.89;
  for (const r of rows) if (edge(r) && /\p{L}{2}/u.test(r.text)) seen.set(key(r), (seen.get(key(r)) ?? new Set()).add(r.page));
  for (const r of rows) {
    const t = r.text.trim();
    if ((edge(r) && ((seen.get(key(r))?.size ?? 0) > 1 || /^(?:page\s*)?[-–\s]*\d{1,4}(?:\s*(?:of|\/)\s*\d+)?[-–\s]*$/i.test(t))) || /^arXiv:\S+\s+\[/.test(t) || (/^\d{1,4}$/.test(t) && r.x + r.w < left - 2)) r.role = 'skip';
  }
}

export function readLayout(pages: PageText[], vocabulary?: Words): Layout {
  const rows = pages.flatMap(join), shaped = rows.some((r) => r.h > 0);
  if (!shaped) return plain(rows);
  const size = (r: Row) => r.end - r.start;
  const texty = rows.filter((r) => size(r) >= 25 && prose(r.text));
  const body = median(texty.map((r) => [r.h, size(r)])) || median(rows.map((r) => [r.h, size(r)]));
  const main = texty.filter((r) => Math.abs(r.h - body) < 0.08 * body);
  const width = median(main.map((r) => [r.w, size(r)]));
  const lefts = [...new Set(main.filter((r) => Math.abs(r.w - width) < 0.06 * width).map((r) => Math.round(r.x)))];
  const atLeft = (r: Row) => lefts.some((x) => Math.abs(x - r.x) <= 2.5);
  furniture(rows, pages, Math.min(...lefts, Infinity));
  const live = rows.filter((r) => r.role !== 'skip');
  const steps = live.flatMap((r, i) => { const p = live[i - 1]; return p && p.page === r.page && main.includes(r) && main.includes(p) && r.y > p.tail.y ? [[r.y - p.tail.y, 1] as [number, number]] : []; });
  const pitch = median(steps) || body * 1.35;
  const below = (p: Row | undefined, r: Row) => !!p && p.page === r.page && r.y > p.tail.y && r.y - p.tail.y <= pitch * 1.28 && r.x < p.tail.x + p.tail.w && p.tail.x < r.x + r.w;

  // 제목은 첫 쪽에서 가장 큰 글씨다
  const first = live.filter((r) => r.page === 0);
  const start = first.findIndex((r, i) => ABSTRACT.test(r.text.trim()) || (/^(?:1|I)\.?\s/.test(r.text) && isHeading(r.text)) || (i > 0 && r.w > 0.9 * width && r.h < 1.1 * body && prose(r.text) && !!first[i + 1] && prose(first[i + 1].text) && below(r, first[i + 1])));
  const top = first.slice(0, start < 0 ? 12 : start).filter((r) => /\p{L}{3}/u.test(r.text) && r.y < pages[0].height * 0.6);
  const biggest = Math.max(0, ...top.map((r) => r.h));
  const big = top.filter((r) => r.h > 0.93 * biggest), from = big[0] ? live.indexOf(big[0]) : -1;
  const run: Row[] = [];
  if (biggest > 1.18 * body) for (let i = from; live[i]?.page === 0 && live[i].h > 0.9 * biggest && run.length < 6; i++) run.push(live[i]);
  const title = flow(run.map((r) => r.text).join('\n'), vocabulary);
  if (start > 0) first.slice(0, start).forEach((r) => { r.role = 'front'; }); else run.forEach((r) => { r.role = 'front'; });

  const spotted = live.filter((r) => isHeading(r.text) && r.h > 0.95 * body), many = (re: RegExp) => new Set(spotted.map((r) => r.text.trim().match(re)?.[1]).filter(Boolean)).size >= 3;
  const roman = many(/^([IVX]{1,5})\.\s/) && !many(/^(\d{1,2})\.?\s/), numbered = roman || many(/^(\d{1,2})\.?\s/), depthOf = numbering(roman);
  const heads: Head[] = [];
  let appendix = false, topSize = 0, marks = 0;
  const head = (title: string, r: Row, depth: number) => { section = title; if (!heads.length || heads[heads.length - 1].title !== title) heads.push({ title, depth, page: r.page, y: r.y, start: r.start }); };
  const page = (r: Row) => pages[r.page].text;
  let section = '', refs = false, prev: Row | undefined;
  /** 마지막 본문 줄. 문장이 그림이나 쪽을 건너 이어지는지 본다. */
  let last: Row | undefined;
  const add = (r: Row, role: Role, cut = false) => {
    if (role === 'body' && r.lead && !/^\p{Ll}/u.test(page(r).slice(r.lead, r.end)) && (!last || last !== prev || ended(last.text)) && !/[.:?!]$/.test(page(r).slice(r.start, r.lead).trim())) {
      // 문단 앞의 굵은 소제목은 뒤의 문장과 떼어 놓는다
      rows.splice(rows.indexOf(r), 0, { ...r, end: r.lead, text: page(r).slice(r.start, r.lead), role: 'body', section, cut: true });
      Object.assign(r, { start: r.lead, text: page(r).slice(r.lead, r.end) }); cut = true;
    }
    r.role = role; r.section = section; r.cut = cut; prev = r; if (role === 'body') last = r; };
  /** 바로 앞 본문과 사이가 벌어진 새 문단. "다음 세 가지를 쓴다:" 뒤의 소제목이 앞 문장에 붙지 않게 한다. */
  const apart = (r: Row) => !!last && prev === last && last.page === r.page && r.y > last.tail.y && !below(last, r) && !/^[a-z]{2}/.test(r.text.trim()) && /[:.!?]$/.test(last.text.trim());
  const todo = live.filter((r) => r.role === 'body');

  for (let i = 0; i < todo.length; i++) {
    const r = todo[i], t = r.text.trim(), next = todo[i + 1], up = prev?.page === r.page ? prev : undefined;
    const gap = !below(up, r) || r.y - up!.tail.y > pitch * 1.12 || up!.role !== 'body';

    const lead = t.match(ABSTRACT);
    if (lead) {
      const rest = r.text.search(/\S/) + lead[0].length;
      head(lead[1][0].toUpperCase() + lead[1].slice(1).toLowerCase(), r, 0); refs = false; last = undefined;
      if (lead[0].length >= t.length) { add(r, 'head'); continue; }
      rows.splice(rows.indexOf(r), 0, { ...r, end: r.start + rest, text: r.text.slice(0, rest), role: 'head', section });
      Object.assign(r, { start: r.start + rest, text: r.text.slice(rest) });
      add(r, 'body', true); continue;
    }
    const inline = !refs && gap && t.match(RUNIN);
    const deep = inline && !MATH.test(inline[1]) ? depthOf(inline[1], appendix) : null;
    if (inline && deep !== null) {
      const rest = r.text.search(/\S/) + inline[0].length;
      head(flow(inline[1], vocabulary), r, deep);
      rows.splice(rows.indexOf(r), 0, { ...r, end: r.start + rest, text: r.text.slice(0, rest), role: 'head', section });
      Object.assign(r, { start: r.start + rest, text: r.text.slice(rest) });
      add(r, 'body', true); continue;
    }
    if (gap && !MATH.test(t) && r.h > (/^\d{1,2}\.\d/.test(t) ? 0.8 : 0.88) * body && (!last || r.h > 1.06 * body || ended(last.text) || last.page !== r.page || !below(last, r))) {
      const known = isHeading(t) && (r.h > 1.06 * body || !/,/.test(t));
      const large = r.h > 1.1 * body && r.h < 2.2 * body && t.length <= 90 && /^[A-Z가-힣]/.test(t) && !/[.,;:]$/.test(t) && !!next && next.page === r.page && next.y > r.y && next.y - r.tail.y < 4 * body && (prose(next.text) || isHeading(next.text)) && (!numbered || (atLeft(r) && topSize > 0 && Math.abs(r.h - topSize) < 0.03 * topSize));
      const digits = /^(?:\d{1,2}|[A-Z]|[IVX]{1,5}(?=\.))(?:\.\d{1,2})*\.?\s/.test(t), open = refs ? (known && (r.h > 1.05 * (up?.h ?? body) || r.h > 1.05 * body || /^(?:appendix|부록)/i.test(t))) || large : known || large;
      const depth = !open ? null : digits ? depthOf(t, appendix || (r.h > 1.06 * body && topSize > 0 && Math.abs(r.h - topSize) < 0.03 * topSize)) : 0;
      if (depth !== null) {
        if (digits && depth === 0) topSize = r.h;
        const parts = [r];
        while (todo[i + 1] && r.h > 1.06 * body && Math.abs(todo[i + 1].h - r.h) < 0.04 * r.h && below(parts[parts.length - 1], todo[i + 1]) && (Math.abs(todo[i + 1].x - r.x) < 4 * body || Math.abs(todo[i + 1].x + todo[i + 1].w / 2 - r.x - r.w / 2) < body) && !isHeading(todo[i + 1].text)) parts.push(todo[++i]);
        head(flow(parts.map((x) => x.text).join('\n'), vocabulary), r, depth); refs = REFS.test(section); appendix ||= refs || /^(?:appendix|부록)/i.test(section); last = undefined;
        for (const x of parts) add(x, 'head');
        continue;
      }
    }
    if (CAPTION.test(t) && (gap || ended(up!.text) && up!.h > r.h)) {
      add(r, 'caption', true);
      let text = t;
      while (todo[i + 1] && Math.abs(todo[i + 1].h - r.h) < 0.07 * r.h && below(todo[i], todo[i + 1]) && !(ended(text) && !prose(todo[i + 1].text)) && !CAPTION.test(todo[i + 1].text)) { text = todo[++i].text; add(todo[i], 'caption'); }
      // 알고리즘은 설명 뒤에 붙은 줄이 모두 한 덩어리다
      if (/^(?:algorithm|알고리즘)/i.test(t)) for (let k = 0; below(todo[i], todo[i + 1] ?? r); k++) add(todo[++i], 'float', !k);
      continue;
    }
    if (r.h < 0.93 * body && !refs && lefts.some((x) => r.x > x - 4 && r.x < x + 30) && r.y > pages[r.page].height * (NOTE.test(t) ? 0.45 : 0.8) && !(up?.role === 'body' && below(up, r) && Math.abs(up.h - r.h) < 0.05 * r.h) && (NOTE.test(t) || (r.page === 0 && prose(t)))) {
      add(r, 'note', true);
      while (todo[i + 1] && todo[i + 1].h < 0.93 * body && below(todo[i], todo[i + 1])) { i++; add(todo[i], 'note', NOTE.test(todo[i].text.trim()) && ended(todo[i - 1].text)); }
      continue;
    }
    if (refs) {
      // 참고문헌 뒤쪽에 놓인 그림과 표
      const entry = /^(?:\[[^\]\s]{1,14}\]|\d{1,3}\.\s)/.test(t);
      if (entry) marks++;
      const stray = !entry && (marks > 1 ? (up ? up.role !== 'ref' || (!below(up, r) && ended(up.text)) : ended(prev?.text ?? '')) : !atLeft(r) && (up ? up.role === 'float' || (!below(up, r) && ended(up.text)) : t.length < 20));
      if (stray) add(r, 'float', !below(up, r)); else add(r, 'ref');
      continue;
    }

    const { good } = words(t), small = r.h < 0.93 * body, beside = !!last && sameLine(last, r) && last.page === r.page && r.x >= last.tail.x + last.tail.w - 4 && r.x - last.tail.x - last.tail.w < 3 * body, follows = !!last && (up === last || up?.role === 'math') && below(last, r) && Math.abs(r.x - last.tail.x) < 4 * body;
    // 제곱근, 분수, 첨자 때문에 떨어져 나온 같은 줄의 나머지
    if (beside) { add(r, 'body'); if (last) Object.assign(r, { tail: { x: r.tail.x, y: r.tail.y === r.y ? (up === r ? last.y : r.y) : r.tail.y, w: r.tail.w } }); continue; }
    if (follows && !small && atLeft(r) && !figures(t) && !ended(last!.text)) { add(r, 'body'); continue; }
    if (follows && small && r.h > 0.75 * body && good > 0 && !ended(last!.text) && !figures(t)) { add(r, 'body'); continue; }
    if (small) {
      // 작은 글씨 문단: 앞이 끝난 뒤 세 줄 넘게 이어지면 본문으로 본다 (초록, 인용문)
      let n = 0;
      while (todo[i + n] && Math.abs(todo[i + n].h - r.h) < 0.05 * r.h && prose(todo[i + n].text) && (!n || below(todo[i + n - 1], todo[i + n]))) n++;
      const quiet = (follows && Math.abs(last!.h - r.h) < 0.06 * r.h && good > 0) || (n >= 3 && r.w > 0.8 * width && (!last || ended(last.text)));
      if (quiet) { add(r, 'body', BULLET.test(t)); continue; }
      if (!MATH.test(t) || prose(t)) { add(r, 'float', !below(up, r) || up?.role !== 'float'); continue; }
    }
    if (r.h < 1.3 * body && !small && (prose(t) || (atLeft(r) && good > 0 && r.w > 0.5 * width && !figures(t) && !r.lead) || (follows && !MATH.test(t) && (good > 0 || /[.)\]]$/.test(t))) || (atLeft(r) && good > 0 && up?.role === 'math'))) { add(r, 'body', apart(r) || (BULLET.test(t) && (!last || /[.!?:;]$/.test(last.text.trim())))); continue; }

    // 문장이 아닌 줄의 묶음: 본문 줄 사이면 수식, 아니면 표나 그림 속 글자
    let j = i;
    const loose = (x: Row) => !prose(x.text) && !CAPTION.test(x.text.trim()) && !isHeading(x.text) && !(atLeft(x) && words(x.text).good > 0 && x.w > 0.5 * width && !figures(x.text) && !x.lead) && !(last && last.page === x.page && sameLine(last, x) && x.x >= last.tail.x + last.tail.w - 4);
    while (todo[j + 1]?.page === r.page && loose(todo[j + 1]) && Math.abs(todo[j + 1].y - todo[j].tail.y) < 5 * body) j++;
    const group = todo.slice(i, j + 1), after = todo[j + 1];
    if (last && after && last.page === r.page && after.page === r.page && sameLine(last, after) && after.x > last.x) for (const x of group) add(x, 'body');
    else if (last && last.page === r.page && up?.role === 'body' && group.some((x) => MATH.test(x.text)) && !(after && CAPTION.test(after.text.trim()))) group.forEach((x, k) => add(x, 'math', !k));
    else group.forEach((x, k) => add(x, 'float', !k));
    i = j;
  }
  return { rows, title, heads };
}

/** 자리를 모를 때는 줄의 모양만으로 제목을 가린다. */
function plain(rows: Row[]): Layout {
  let section = '', refs = false, before = '';
  const heads: Head[] = [];
  for (const r of rows) {
    const t = r.text.trim(), risky = /^[A-Z][.\s]/.test(t) || t.length > 48;
    if (isHeading(t) && (!risky || !before || ended(before) || /[)\]”"’]$/.test(before) || isHeading(before))) { section = t.replace(/\s+/g, ' '); refs = REFS.test(section); r.role = 'head'; heads.push({ title: section, depth: section.match(/^(?:\d{1,2}|[A-Z])((?:\.\d{1,2})*)/)?.[1].split('.').slice(1).length ?? 0, page: r.page, y: 0, start: r.start }); }
    else if (refs) r.role = 'ref';
    r.section = section; before = t;
  }
  return { rows, title: '', heads };
}

/** 한국어 PDF는 단어 중간에서 줄이 바뀌고, 글자열에는 그 자리가 빈칸이었는지 남지 않는다. 같은 논문에 나온 낱말로 판단한다. */
export type Words = { all: Set<string>; heads: Set<string>; /** 붙임표가 사라진 낱말 → 원래 모양 */ joined: Map<string, string> };
const TAIL = /^(?:은|는|이|가|을|를|에|의|와|과|로|도|만|서|며|면|고|다|된다|한다|이다|에서|으로|에는|에도|까지|부터)$/, ALONE = /^(?:이|그|저|수|두|세|네|한|더|각|및|등|또|약|총|새|큰|즉|단|위|때|것|본|층|곳|값|쪽)$/;

export function wordsOf(pages: string[]): Words {
  const all = new Set<string>(), heads = new Set<string>(), joined = new Map<string, string>(), text = pages.join('\n');
  for (const line of text.split('\n')) {
    const w = line.match(/[가-힣]+/g) ?? [];
    // 줄의 처음과 끝은 갈라진 조각일 수 있어 뺀다
    for (const x of w.slice(1, -1)) if (x.length > 1) { all.add(x); for (let i = 2; i <= x.length; i++) heads.add(x.slice(0, i)); }
  }
  // "low-\ndimensional"은 "lowdimensional"로 읽힌다. 다른 곳에 "low-dimensional"이 있으면 되돌린다.
  for (const w of text.match(/\b[A-Za-z]+(?:-[a-z]+)+\b/g) ?? []) joined.set(w.replace(/-/g, '').toLowerCase(), w.toLowerCase());
  return { all, heads, joined };
}

function split(a: string, b: string, words: Words): boolean {
  const j = a + b;
  if (a.length + 1 >= 2 && words.heads.has(j.slice(0, a.length + 1)) && !(words.all.has(a) && words.all.has(b))) return true;
  if (TAIL.test(b) && !ALONE.test(a)) return true;
  return a.length === 1 && !ALONE.test(a);
}

/** 줄 끝에서 하이픈으로 갈라진 단어를 잇고, 문장 끝에 붙은 각주 번호를 떼고, 줄바꿈을 빈칸으로 바꾼다. */
export const flow = (t: string, words?: Words) => {
  // 옛 글꼴은 악센트를 글자와 떨어뜨려 놓는다 ("Ruckl ¨ e")
  let s = t.replace(/(\p{L}) [¨´`ˆ˜¸] ([b-z])(?= )/gu, '$1$2').replace(/\s[¨´`ˆ˜¸](?=\s)/g, '').replace(/(\p{L})[\u2010\u00ad]\s*\n?\s*(?=\p{Ll})/gu, '$1').replace(/((?:\p{Ll}{2}|[)\]])[.!?])\d{1,2}(?=\s+[A-Z가-힣]|\s*$)/gu, '$1');
  if (words) {
    s = s.replace(/([가-힣]+)\n([가-힣]+)/g, (_, a: string, b: string) => a + (split(a, b, words) ? '' : ' ') + b);
    if (words.joined.size) s = s.replace(/[A-Za-z]{6,}/g, (w) => { const o = words.joined.get(w.toLowerCase()); return o ? (w[0] === w[0].toUpperCase() ? o[0].toUpperCase() + o.slice(1) : o) : w; });
  }
  return s.replace(/\s+/g, ' ').trim();
};

const NUMBER = String.raw`(?:(?:\d{1,2}|[A-Z])(?:\.\d{1,2}){0,3}\.?|[IVX]{1,5}\.)`;
const NUMBERED = new RegExp(String.raw`^${NUMBER}\s+\S`);
const NAMED = /^(?:abstract|introduction|references|bibliography|acknowledge?ments?|conclusions?|related work|(?:neurips |paper )?checklist|(?:ethics|reproducibility|impact) statement|broader impacts?|author contributions|supplementary materials?|appendix(?:\s.{0,60})?|초록|서론|결론|참고\s?문헌|관련 연구|감사의 글|부록.{0,40})$/i;

export function isHeading(line: string): boolean {
  const t = line.trim();
  if (t.length < 2 || t.length > 100 || !(NUMBERED.test(t) || NAMED.test(t)) || /[=≤≥≈∈∑∏∫+|<>→]/.test(t)) return false;
  // "3 of the models ..." 처럼 본문이 숫자로 시작하는 줄을 거른다
  const rest = t.replace(new RegExp(`^${NUMBER}\\s+`), '');
  if (rest !== t && (!/^[A-Z가-힣(“"]/.test(rest) || !/\p{L}{2}/u.test(rest))) return false;
  return !/[.,;:]$/.test(t);
}

/** 쪽 끝에서 갈라진 단어에 쪽 번호가 붙는다("lan-" 다음의 8이 "lan8"이 된다). 번호를 이음표로 바꾼다. */
export function unpage(pages: string[]): string[] {
  const votes = new Map<number, number>();
  pages.forEach((p, i) => { const m = p.trimEnd().match(/(?:^|\n)\s*(\d{1,4})$/); if (m) votes.set(Number(m[1]) - i, (votes.get(Number(m[1]) - i) ?? 0) + 1); });
  const [shift, n] = [...votes].sort((a, b) => b[1] - a[1])[0] ?? [0, 0];
  if (n < 2) return pages;
  return pages.map((p, i) => { const m = p.match(/(\p{L})(\d{1,4})\s*$/u); return m && Number(m[2]) === i + shift ? p.slice(0, m.index! + m[1].length) + '\u00ad'.padEnd(p.length - m.index! - m[1].length) : p; });
}

/** 심사용 원고의 줄 번호를 지운다. 자리를 지키려고 빈칸으로 바꾸고, 갈라진 단어 사이였으면 이을 수 있게 하이픈으로 남긴다. */
export function unnumber(pages: string[]): string[] {
  const token = /(?<![\d.,])\d{1,4}(?![\d.,%])/g;
  const edges = pages.map((p) => [...p.matchAll(token)].filter((m) => { const b = p[m.index - 1], a = p[m.index + m[0].length]; return b === undefined || b === '\n' || a === undefined || a === '\n'; }));
  const flat = edges.flat().map((m) => Number(m[0]));
  const steps = flat.filter((n, i) => i && (n === flat[i - 1] + 1)).length, lines = pages.reduce((n, p) => n + p.split('\n').length, 0);
  if (steps < 20 || steps < 0.3 * lines) return pages;
  return pages.map((p, k) => {
    const run = edges[k].map((m) => Number(m[0])), first = run.findIndex((n, i) => [1, 2, 3, 4].includes(run[i + 1] - n));
    if (first < 0) return p;
    const out = [...p].length === p.length ? p.split('') : null;
    if (!out) return p;
    let want = run[first], from = edges[k][first].index;
    for (const m of p.matchAll(token)) {
      const at = m.index, n = Number(m[0]), end = at + m[0].length;
      if (at < from || n < want || n > want + 4) continue;
      const before = p.slice(Math.max(0, at - 2), at), after = p.slice(end, end + 2);
      const edge = /(^|\n|\s)$/.test(before) || /^(\n|$)/.test(after), glued = /\p{L}$/u.test(before) && /^\s\p{Ll}/u.test(after);
      if (!edge && !glued) continue;
      for (let i = at; i < end; i++) out[i] = ' ';
      if (glued) out[at] = '\u00ad';
      want = n + 1; from = end;
    }
    return out.join('').replace(/(\p{L})[-\u2010](?=\s{3,}\p{Ll})/gu, '$1\u00ad');
  });
}

const SMALL = /^(?:a|an|the|of|for|in|on|and|or|to|with|by|via|from|at|as|is|are|be)$/;
/** 전부 대문자로 찍힌 제목을 본문에 가장 자주 나온 표기로 바꾼다. "LORA: LOW-RANK"는 "LoRA: Low-Rank"가 된다. */
export function recase(title: string, text: string): string {
  if (/\p{Ll}/u.test(title) || !/[A-Z]{3}/.test(title)) return title;
  const seen = new Map<string, Map<string, number>>();
  for (const w of text.match(/[A-Za-z][A-Za-z0-9]*/g) ?? []) { const m = seen.get(w.toLowerCase()) ?? new Map(); m.set(w, (m.get(w) ?? 0) + 1); seen.set(w.toLowerCase(), m); }
  return title.replace(/[A-Za-z][A-Za-z0-9]*/g, (w, at: number) => {
    const low = w.toLowerCase(), usual = [...(seen.get(low) ?? [])].sort((a, b) => b[1] - a[1])[0]?.[0];
    if (usual && /[A-Z]/.test(usual.slice(1))) return usual;
    return SMALL.test(low) && at > 0 && !/[:.?!]\s*$/.test(title.slice(0, at)) ? low : low[0].toUpperCase() + low.slice(1);
  });
}

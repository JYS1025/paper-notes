import { knows } from './math.ts';

/**
 * AI가 쓴 글의 꾸밈을 읽는다: 굵게, 기울임, 코드, 수식. Mac 앱의 Rich.swift와 같은 규칙이다.
 * 한글에서는 `**LoRA(저랭크)**는`처럼 조사가 바로 붙어 마크다운 규칙대로 읽으면 풀리지 않으므로 직접 읽는다.
 */
export type Run = { text: string; bold?: boolean; italic?: boolean; code?: boolean; math?: boolean };

const space = (x?: string) => !!x && /\s/.test(x), digit = (x?: string) => !!x && /[0-9]/.test(x), ascii = (x?: string) => !!x && /^[A-Za-z]$/.test(x), word = (x?: string) => !!x && /[\p{L}\p{N}]/u.test(x);
const close = (c: string[], i: number) => { for (let j = i, d = 0; j < c.length; j++) { if (c[j] === '{') d++; else if (c[j] === '}' && --d === 0) return j; } return -1; };

/** N_opt, C^a, 10^-4처럼 맨글로 쓴 첨자가 어디까지인지. 글자 하나나 수 뒤에 붙은 것만 본다. */
function script(c: string[], i: number): number {
  const plain = (x?: string) => !!x && /^[A-Za-zα-ωΑ-Ω]$/.test(x);
  if (i > 0 && (plain(c[i - 1]) || digit(c[i - 1]) || '_^\\/.'.includes(c[i - 1]))) return -1;
  let k = i;
  if (plain(c[i])) k++; else { while (digit(c[k])) k++; if (k === i || c[k] !== '^') return -1; }
  // 같은 첨자가 두 번 이어지면 수식이 아니라 a_long_name 같은 이름이다
  const seen = new Set<string>();
  while (k + 1 < c.length && (c[k] === '_' || c[k] === '^')) {
    if (seen.has(c[k])) return -1;
    seen.add(c[k]);
    if (c[k + 1] === '{') { const e = close(c, k + 1); if (e < 0) return -1; k = e + 1; continue; }
    let j = k + 1;
    if ('-+*'.includes(c[j])) j++;
    const from = j; while (ascii(c[j]) || digit(c[j])) j++;
    if ((j === from && c[k + 1] !== '*') || j - from > 7) return -1;
    k = j;
  }
  return seen.size && c[k] !== '_' && c[k] !== '^' ? k : -1;
}
/** N_opt를 N_{\mathrm{opt}}로 바꾼다. LaTeX에서는 묶지 않으면 첫 글자만 첨자가 된다. */
const braced = (s: string) => s.replace(/([_^])(?!\{)([^_^]+)/g, (_, m: string, t: string) => m + (t.length === 1 ? t : /^[A-Za-z]+$/.test(t) ? `{\\mathrm{${t}}}` : `{${t}}`));

/** open은 아직 받는 중인 글이다. 덜 닫힌 굵은 글씨는 끝까지 굵게 하고, 덜 온 수식은 감춘다. */
export function runs(s: string, open = false): Run[] {
  const c = [...s], out: Run[] = [];
  let text = '', bold = false, italic = false, i = 0;
  const has = (t: string, k: number) => c[k] === t[0] && (t.length < 2 || c[k + 1] === t[1]);
  const find = (t: string, k: number) => { for (let j = k; j < c.length; j++) if (has(t, j) && !(c[j - 1] === '\\' && t[0] !== '\\')) return j; return -1; };
  const put = (r: Run) => { out.push({ text: r.text, ...(bold ? { bold } : {}), ...(italic && !r.math ? { italic } : {}), ...(r.code ? { code: true } : {}), ...(r.math ? { math: true } : {}) }); };
  const flush = () => { if (text) put({ text }); text = ''; };
  const math = (t: string) => { flush(); if (t.trim()) put({ text: t.trim(), math: true }); };
  const cut = (a: number, b: number) => c.slice(a, b).join('');
  scan: while (i < c.length) {
    const ch = c[i];
    for (const [a, b] of [['\\(', '\\)'], ['\\[', '\\]'], ['$$', '$$']]) if (has(a, i)) {
      const e = find(b, i + 2);
      if (e >= 0) { math(cut(i + 2, e)); i = e + 2; continue scan; }
      if (open) break scan;
    }
    if (ch === '$' && c[i + 1] !== undefined && !space(c[i + 1]) && c[i + 1] !== '$') {
      // 돈을 뜻하는 $와 가리려고, 닫는 $ 앞에 빈칸이 있거나 뒤에 숫자가 오면 수식으로 보지 않는다
      const e = find('$', i + 1);
      if (e > 0 && !space(c[e - 1]) && !digit(c[e + 1])) { math(cut(i + 1, e)); i = e + 1; continue; }
    }
    if (ch === '`') { const e = find('`', i + 1); if (e > i + 1) { flush(); put({ text: cut(i + 1, e), code: true }); i = e + 1; continue; } }
    if (has('**', i)) {
      if (bold) { flush(); bold = false; i += 2; continue; }
      const e = find('**', i + 2);
      if (e < 0 ? open : e > i + 2) { flush(); bold = true; i += 2; continue; }
      if (open) { i += 2; continue; }
    } else if (ch === '*') {
      if (italic) { if (i > 0 && !space(c[i - 1])) { flush(); italic = false; i++; continue; } } else if (c[i + 1] !== undefined && !space(c[i + 1]) && !word(c[i - 1])) {
        const e = find('*', i + 1);
        if (e > 0 && !has('**', e) && !space(c[e - 1])) { flush(); italic = true; i++; continue; }
      }
    }
    if (ch === '\\' && c[i + 1] !== undefined) {
      if ('*_$`#[]()\\'.includes(c[i + 1])) { text += c[i + 1]; i += 2; continue; }
      // 수식 표시 없이 쓴 명령
      let j = i + 1; while (ascii(c[j])) j++;
      if (j > i + 1 && knows(cut(i + 1, j))) {
        while (j < c.length && '{_^'.includes(c[j])) { if (c[j] === '{') { const e = close(c, j); if (e < 0) break; j = e + 1; } else { j++; if (j < c.length && c[j] !== '{') j++; } }
        math(cut(i, j)); i = Math.min(j, c.length); continue;
      }
    }
    if (ch === '[') { const e = find('](', i + 1), f = e < 0 ? -1 : find(')', e + 2); if (f > 0 && !cut(i + 1, e).includes('[')) { text += cut(i + 1, e); i = f + 1; continue; } }
    const e = script(c, i);
    if (e > 0) { math(braced(cut(i, e))); i = e; continue; }
    text += ch; i++;
  }
  flush();
  return out;
}

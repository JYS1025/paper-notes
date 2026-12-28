import type { Lang, Mark } from '../db.ts';
import { counterpart, norm, type Pair } from './align.ts';
import type { Sentence } from './sentences.ts';

export type Part = { text: string; on: boolean };
/** 핵심 노트의 한 줄: 칠한 대목의 영어 원문과 앞뒤 문장 */
export type Row = {
  mark: Mark; section: string; order: number; page: number | null; before: string; parts: Part[]; after: string;
  /** 원문을 찾지 못해 칠한 문장을 그대로 보여 주는 경우 */
  missing: boolean; unsure: boolean; other: string;
};

/** 문장 안에서 칠한 글이 있는 자리를 찾는다. 띄어쓰기와 줄바꿈 하이픈 차이는 무시한다. */
export function cut(text: string, quote: string): Part[] {
  const want = norm(quote);
  if (!want || want.length >= norm(text).length) return [{ text, on: true }];
  const at: number[] = [];
  let flat = '';
  [...text].forEach((_, i, all) => { const n = norm(all[i]); for (const c of n) { flat += c; at.push(i); } });
  const k = flat.indexOf(want);
  if (k < 0) return [{ text, on: true }];
  const chars = [...text], a = at[k], b = at[k + want.length - 1] + 1;
  return [{ text: chars.slice(0, a).join(''), on: false }, { text: chars.slice(a, b).join(''), on: true }, { text: chars.slice(b).join(''), on: false }].filter((p) => p.text);
}

export function rows(marks: Mark[], texts: Partial<Record<Lang, Sentence[]>>, pairs: Pair[]): Row[] {
  const en = texts.en ?? [], marked = new Set<number>();
  const base = marks.map((mark) => {
    let ids: number[] = [], unsure = false;
    if (mark.lang === 'en') ids = mark.sentences;
    else for (const n of mark.sentences) { const c = counterpart(pairs, 'ko', n); if (c) { ids.push(...c.ids); unsure ||= !c.sure; } }
    ids = [...new Set(ids)].filter((n) => en[n]).sort((a, b) => a - b);
    ids.forEach((n) => marked.add(n));
    return { mark, ids, unsure };
  });
  return base.map(({ mark, ids, unsure }) => {
    const own = texts[mark.lang] ?? [];
    const other = mark.lang === 'ko' ? mark.quote : ids.flatMap((n) => counterpart(pairs, 'en', n)?.ids ?? []).filter((n, i, a) => a.indexOf(n) === i).map((n) => texts.ko?.[n]?.text ?? '').join(' ');
    if (!ids.length) {
      const s = own[mark.sentences[0]];
      return { mark, section: s?.section ?? '', order: (mark.lang === 'en' ? 0 : 1e6) + mark.page * 1000 + mark.y / 10, page: mark.lang === 'en' ? mark.page : null, before: '', parts: mark.quote ? [{ text: mark.quote, on: true }] : [], after: '', missing: mark.lang === 'ko', unsure: false, other };
    }
    const first = en[ids[0]], last = en[ids[ids.length - 1]], text = ids.map((n) => en[n].text).join(' ');
    /** 같은 흐름에서 바로 앞뒤 문장. 본문 사이에 낀 그림 설명이나 각주는 건너뛴다. */
    const beside = (s: Sentence, step: 1 | -1): Sentence | undefined => { let n = s.n + step; while (en[n] && en[n].aside !== s.aside) n += step; return en[n]?.section === s.section && s.aside !== 'ref' && s.aside !== 'float' ? en[n] : undefined; };
    const near = (s?: Sentence) => (s && !marked.has(s.n) ? s.text : ''), next = beside(last, 1), then = next && beside(next, 1);
    const isText = ['highlight', 'underline', 'strikeout', 'squiggly'].includes(mark.subtype);
    return {
      mark, section: first.section, order: ids[0] + (mark.y / 1e5), page: first.page,
      before: near(beside(first, -1)), after: then && marked.has(then.n) ? '' : near(next),
      parts: isText ? (mark.lang === 'en' ? cut(text, mark.quote) : [{ text, on: true }]) : [{ text, on: false }],
      missing: false, unsure, other,
    };
  }).sort((a, b) => a.order - b.order);
}

export function toMarkdown(title: string, list: Row[], kindName: (m: Mark) => string, links: { relation: string; title: string; reason: string }[]): string {
  const out = ['---', `title: ${JSON.stringify(title)}`, '---', '', `# ${title}`];
  let section = '\0';
  for (const r of list) {
    if (r.section !== section) { section = r.section; out.push('', `## ${section || '본문'}`); }
    const quote = r.parts.map((p) => (p.on ? `==${p.text.trim()}==` : p.text.trim())).join(' ');
    out.push('', `> ${[r.before, quote, r.after].filter(Boolean).join(' ')}`, '', `${[kindName(r.mark), r.page === null ? '' : `p.${r.page + 1}`].filter(Boolean).join(', ')}`);
    if (r.mark.memo) out.push('', r.mark.memo);
  }
  if (links.length) { out.push('', '## 연결'); for (const l of links) out.push(`- ${l.relation}: [[${l.title}]]${l.reason ? ` ${l.reason}` : ''}`); }
  return out.join('\n') + '\n';
}

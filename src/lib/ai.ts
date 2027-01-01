import type { Lang } from '../db.ts';
import type { Data } from '../sync/merge.ts';
import type { Sentence } from './sentences.ts';
import { visualTitle } from './visual.ts';

/** 요약과 대화, Mac에 하는 부탁을 기록으로 적는 법. Mac 앱의 Help.swift, Chat.swift와 같은 모양이다. */
export type Proof = { n: number; text: string };
export type LineKind = 'answer' | 'research' | 'test';
export const LINE_KINDS: Record<LineKind, string> = { answer: '답', research: '연구 질문', test: '확인 방법' };
export type Line = { id: string; part: string; text: string; proofs: Proof[]; mine: boolean; kind?: LineKind | null; mark?: string | null; about?: string | null };
export type Summary = { parts: { id: string; title: string; lines: Line[] }[]; lang: Lang; model: string; at: number; cut: boolean; noted: boolean };
export type Turn = { id: string; who: 'me' | 'ai'; text: string; quote?: string | null; proofs: Proof[]; at: number; stopped: boolean; by?: string | null };
/** wait는 Mac을 기다리는 중, work는 답하는 중, stop은 여기서 그만두라고 한 것이다 */
export type Ask = {
  id: string; paperId: string; what: 'summary' | 'ask'; state: 'wait' | 'work' | 'done' | 'fail' | 'stop'; noted: boolean; at: number; by: string; updatedAt: number;
  beat?: number; text?: string; parts?: { title: string; lines: string[] }[] | null; error?: string;
};

const under = <T,>(r: Data, head: string) => Object.entries(r).filter(([k, v]) => k.startsWith(head) && v).map(([k, v]) => ({ ...(v as T), id: k.slice(head.length) }));

export function readSummary(r: Data | undefined): Summary | null {
  const order = (r?.order ?? []) as { id: string; title: string; lines: string[] }[];
  if (!r || !order.length) return null;
  const left = new Map(under<Omit<Line, 'id'>>(r, 'line:').map((l) => [l.id, { ...l, proofs: l.proofs ?? [] }]));
  const take = (id: string) => { const l = left.get(id); left.delete(id); return l ? [l] : []; };
  const parts = order.map((p) => ({ id: p.id, title: p.title, lines: p.lines.flatMap(take) }));
  // 다른 기기가 차례를 바꾸는 동안 더한 줄은 제 묶음의 끝에 둔다
  for (const l of [...left.values()].sort((a, b) => (a.id < b.id ? -1 : 1))) (parts.find((p) => p.id === l.part) ?? parts[parts.length - 1]).lines.push(l);
  return { parts, lang: (r.lang as Lang) ?? 'en', model: String(r.model ?? ''), at: Number(r.at ?? 0), cut: !!r.cut, noted: !!r.noted };
}
export const readTurns = (r: Data | undefined): Turn[] => (r ? under<Omit<Turn, 'id'>>(r, 'turn:').map((t) => ({ ...t, proofs: t.proofs ?? [] })).sort((a, b) => a.at - b.at || Number(a.who === 'ai') - Number(b.who === 'ai') || (a.id < b.id ? -1 : 1)) : []);

/** 답 한 덩이. 문단, 목록의 한 줄, 작은 제목, 그림. open은 그림을 아직 다 받지 못했다는 뜻이다. */
export type Block = { kind: 'text' | 'item' | 'title' | 'code' | 'visual'; text: string; ids: number[]; name?: string; open?: boolean };
const REF = /\s*\[\[\s*(\d+(?:\s*[,;]\s*\d+)*)\s*\]\]/g, HALF = /\s*\[(?:\[[\d\s,;]*\]?)?$/, ITEM = /^(?:[-*•]|\d{1,2}[.)])\s+/, TITLE = /^#{1,6}\s+/;
/** 답을 덩이로 나누고, 번호는 글에서 떼어 덩이에 붙인다. 받는 중이면 덜 온 번호를 감춘다. */
export function blocks(reply: string, done = true): Block[] {
  const out: Block[] = [];
  let code = false, joins = false;
  for (const raw of (done ? reply : reply.replace(HALF, '')).split('\n')) {
    const last = out[out.length - 1];
    if (raw.trim().startsWith('```')) {
      code = !code; joins = false;
      const name = code ? visualTitle(raw) : null;
      if (code) out.push(name ? { kind: 'visual', text: '', ids: [], name, open: true } : { kind: 'code', text: '', ids: [] }); else if (last.kind === 'visual') last.open = false;
      continue;
    }
    if (code) { last.text += (last.text ? '\n' : '') + raw; continue; }
    const ids = [...raw.matchAll(REF)].flatMap((m) => m[1].match(/\d+/g)!.map(Number)), l = raw.replace(REF, '').trim();
    // 목록 표시만 있고 글이 없는 줄은 받다가 멈춘 자리다
    if (!l || '-*•'.includes(l)) { if (ids.length && last) last.ids.push(...ids); joins = false; continue; }
    const item = l.match(ITEM)?.[0];
    if (TITLE.test(l)) { out.push({ kind: 'title', text: l.replace(TITLE, ''), ids }); joins = false; } else if (item) { out.push({ kind: 'item', text: (/^\d/.test(item) ? `${item.trim()} ` : '') + l.slice(item.length), ids }); joins = false; } else if (joins) { last.text += ` ${l}`; last.ids.push(...ids); } else { out.push({ kind: 'text', text: l, ids }); joins = true; }
  }
  return out.map((b) => ({ ...b, ids: [...new Set(b.ids)] })).filter((b) => b.text || b.open);
}

/** 저장해 둔 근거를 지금 읽은 글에서 다시 찾는다 */
export const locate = (p: Proof, list: Sentence[]): Sentence | undefined => (list[p.n]?.text === p.text ? list[p.n] : list.find((s) => s.text === p.text));

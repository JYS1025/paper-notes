import { db, uid, type Lang } from '../db';
import { round } from '../sync/sync';
import type { Ask, Proof } from './ai';

/** 켜진 Mac에 요약과 답을 부탁한다. Mac이 자기 AI 계정으로 답을 만들어 기록으로 돌려준다. */
const after = (was?: { updatedAt?: number }) => Math.max(Date.now(), Number(was?.updatedAt ?? 0) + 1);

async function send(paperId: string, what: Ask['what'], noted: boolean) {
  const id = `${paperId}:${what}`, was = await db.asks.get(id), at = after(was);
  await db.asks.put({ id, paperId, what, state: 'wait', noted, at, by: '', text: '', parts: null, error: '', updatedAt: at });
  void round(true);
}
export const askSummary = (paperId: string, noted: boolean) => send(paperId, 'summary', noted);

export async function askQuestion(paperId: string, text: string, quote: string, noted: boolean, lang: Lang) {
  await db.transaction('rw', db.talks, async () => {
    const was = await db.talks.get(paperId), at = after(was);
    await db.talks.put({ lang, ...was, id: paperId, paperId, updatedAt: at, [`turn:${uid()}`]: { who: 'me', text, quote: quote || null, proofs: [] as Proof[], at, stopped: false, by: null } });
  });
  await send(paperId, 'ask', noted);
}
/** 이미 적은 물음의 답을 다시 부탁한다 */
export const askAgain = (a: Ask) => send(a.paperId, a.what, a.noted);

export async function stopAsk(a: Ask) { await db.asks.update(a.id, { state: 'stop', updatedAt: after(a) }); void round(true); }

/** 대화를 지운다. 서버와 Mac에서도 지워지도록 말마다 비운다. */
export async function clearTalk(paperId: string) {
  await db.transaction('rw', db.talks, db.asks, async () => {
    const was = await db.talks.get(paperId), a = await db.asks.get(`${paperId}:ask`);
    if (was) await db.talks.put({ ...was, ...Object.fromEntries(Object.keys(was).filter((k) => k.startsWith('turn:')).map((k) => [k, null])), updatedAt: after(was) });
    if (a) await db.asks.put({ ...a, state: 'stop', updatedAt: after(a) });
  });
}
/** 요약의 줄을 고친다. 비우면 지운다. 고친 줄은 다시 만들어도 남는다. */
export async function writeLine(paperId: string, line: string, text: string) {
  await db.transaction('rw', db.summaries, async () => {
    const was = await db.summaries.get(paperId), key = `line:${line}`, old = was?.[key] as object | undefined;
    if (was && old) await db.summaries.put({ ...was, [key]: text.trim() ? { ...old, text: text.trim(), mine: true } : null, updatedAt: after(was) });
  });
}

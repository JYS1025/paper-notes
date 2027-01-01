import { encodeSyncKey, type SyncKey } from '@embedpdf/engine';
import type { SupabaseClient, User } from '@supabase/supabase-js';
import Dexie from 'dexie';
import { useSyncExternalStore } from 'react';
import { alive, db, sha256, uid, type PdfFile } from '../db';
import type { PairFile } from '../lib/align';
import { kindFromColor } from '../lib/kinds';
import { makePairs, storePdf } from '../lib/library';
import { handleOf, readSnapshot } from '../pdf/engine';
import { diff, fromFields, merge, newer, same, settle, stamps, toFields, type AnnoRecord, type Change, type Data, type Kind, type Row } from './merge';

const TABLES = { paper: 'papers', file: 'files', folder: 'folders', mark: 'marks', link: 'links', past: 'past', summary: 'summaries', talk: 'talks', ask: 'asks' } as const;
type Plain = keyof typeof TABLES;
const PLAIN = Object.keys(TABLES) as Plain[], WATCH = [...Object.values(TABLES), 'anno', 'pairs'];
/** 나중에 더한 종류. 서버가 받을 수 있을 때만 보낸다. */
const EXTRA: Kind[] = ['summary', 'talk', 'ask'];
const BUCKET = 'papers', RECENT = 50, MONTH = 30 * 86_400_000;
type Snapshot = { format: string; version: number; base: { sha256: string; sizeBytes: number }; records: AnnoRecord[]; resources: Record<string, string> };

// ── 연결 정보와 상태 ──────────────────────────────────────────

export type Config = { url: string; key: string };
const built: Config = { url: import.meta.env.VITE_SUPABASE_URL ?? '', key: import.meta.env.VITE_SUPABASE_KEY ?? '' };
/** 빌드할 때 넣은 주소가 있으면 기기마다 적지 않아도 된다. */
export const isBuilt = !!(built.url && built.key);
export function config(): Config | null {
  if (isBuilt) return built;
  try { const c = JSON.parse(localStorage.getItem('supabase') ?? 'null') as Config | null; return c?.url && c.key ? c : null; } catch { return null; }
}

export type SyncState = { phase: 'off' | 'out' | 'on'; email: string; busy: boolean; offline: boolean; error: string; pending: number; at: number; /** 서버가 요약과 대화, Mac에 하는 부탁을 받는지 */ ai: boolean };
let state: SyncState = { phase: 'off', email: '', busy: false, offline: false, error: '', pending: 0, at: 0, ai: false };
const listeners = new Set<() => void>();
const set = (change: Partial<SyncState>) => { const next = { ...state, ...change }; if (same(next, state)) return; state = next; listeners.forEach((f) => f()); };
export const syncState = () => state;
export const useSync = () => useSyncExternalStore((f) => { listeners.add(f); return () => listeners.delete(f); }, () => state);

let client: SupabaseClient | null = null, user: User | null = null;

/** 서버가 준 오류를 다음에 할 일이 보이는 말로 바꾼다. */
function explain(e: unknown): { offline: boolean; text: string } {
  const x = e as { code?: string; message?: string; status?: number }, m = x?.message ?? String(e);
  if (!navigator.onLine || /fetch|network|load failed|connection/i.test(m)) return { offline: true, text: '서버에 연결하지 못했습니다.' };
  if (x.code === 'invalid_credentials' || /invalid login/i.test(m)) return { offline: false, text: '이메일이나 비밀번호가 맞지 않습니다.' };
  if (x.code === 'PGRST202' || x.code === '42883') return { offline: false, text: 'Supabase에 필요한 표가 없습니다. supabase/schema.sql을 SQL Editor에서 실행해 주세요.' };
  if (/api key/i.test(m)) return { offline: false, text: '공개 키가 맞지 않습니다. Supabase의 API Keys 화면에서 다시 복사해 주세요.' };
  return { offline: false, text: `동기화하지 못했습니다. ${m}` };
}

// ── 이 기기의 변경 모으기 ──────────────────────────────────────

const keyOf = (kind: string, id: string) => `${kind}:${id}`;
const hasAi = async () => !!(await db.meta.get('kinds'))?.value;
async function keptPapers() { return new Set((await db.papers.toArray()).filter((p) => p.keepLocal).map((p) => p.id)); }

/** 마지막으로 맞춘 뒤 바뀐 것을 모은다. '이 기기에만 보관'한 논문은 보내지 않고, 이미 보냈으면 서버에서 지운다. */
async function collect(): Promise<Change[]> {
  const now = Date.now(), out: Change[] = [], bases = new Map((await db.base.toArray()).map((b) => [b.key, b.data]));
  const files = new Map((await db.files.toArray()).map((f) => [f.id, f])), kept = await keptPapers(), ai = await hasAi();
  const send = (kind: Kind, id: string, papers: (string | undefined)[], make: (base: Data | undefined) => Change | null) => {
    const base = bases.get(keyOf(kind, id));
    if (papers.some((p) => p && kept.has(p))) { if (base) out.push({ kind, id, forget: now }); return; }
    const c = make(base);
    if (c) out.push(c);
  };
  for (const kind of PLAIN) if (ai || !EXTRA.includes(kind)) for (const r of (await db.table(TABLES[kind]).toArray()) as Data[]) {
    const id = String(r.id), papers = kind === 'paper' ? [id] : kind === 'link' ? [r.from as string, r.to as string] : kind === 'folder' ? [] : [r.paperId as string];
    if (kind === 'past' && Number(r.updatedAt) < now - MONTH) { await db.past.delete(id); if (bases.has(keyOf(kind, id))) out.push({ kind, id, forget: now }); continue; }
    send(kind, id, papers, (base) => {
      if (!base && r.deletedAt) return null;
      const fields = diff(toFields(kind, r), base);
      return fields && { kind, id, fields, at: stamps(fields, now) };
    });
  }
  for (const p of await db.pairs.toArray()) if (p.file) send('pairs', p.id, [p.id], (base) => (same(p.file, base?.file) ? null : { kind: 'pairs', id: p.id, fields: { file: p.file }, at: { file: now } }));

  for (const [key] of bases) if (key.startsWith('anno:')) { const id = key.slice(5), f = files.get(id.slice(0, 36)); if (f && kept.has(f.paperId)) out.push({ kind: 'anno', id, forget: now }); }
  for (const a of await db.anno.toArray()) {
    const f = files.get(a.id);
    if (a.synced === a.updatedAt || !f || kept.has(f.paperId)) continue;
    const snap = JSON.parse(a.snapshot) as Snapshot, seen = new Map(snap.records.map((r) => [encodeSyncKey(r.key as SyncKey), r])), before = out.length;
    for (const [k, record] of seen) {
      const base = bases.get(`anno:${a.id}:${k}`)?.record as AnnoRecord | undefined;
      if (!base || newer(record, base) > 0) out.push({ kind: 'anno', id: `${a.id}:${k}`, record: wrap(snap, record) });
    }
    // 저장이 겹쳐 받은 주석이 빠졌으면 마지막으로 받은 것으로 채운다
    const lost = [...bases].filter(([k, b]) => k.startsWith(`anno:${a.id}:`) && (!seen.has(k.slice(42)) || newer(seen.get(k.slice(42))!, b.record as AnnoRecord) < 0));
    if (lost.length) await receive(lost.map(([k, data]) => ({ kind: 'anno', id: k.slice(5), data, rev: 0 })));
    else if (out.length === before) await db.anno.where('id').equals(a.id).modify((x) => { if (x.updatedAt === a.updatedAt) x.synced = a.updatedAt; });
  }
  return out;
}
const wrap = (snap: Snapshot, record: AnnoRecord): Data => ({
  format: snap.format, version: snap.version, base: snap.base, record,
  resources: Object.fromEntries(Object.values(record.resources).filter((id) => id in snap.resources).map((id) => [id, snap.resources[id]])),
});

// ── 받은 것 얹기 ──────────────────────────────────────────────

/** 보내지 못한 표시나 주석이 있는 논문들 */
async function papersOf(changes: Change[]) {
  const out = new Set<string>();
  for (const c of changes) if (c.kind === 'mark' || c.kind === 'past') out.add(String((await db.table(TABLES[c.kind]).get(c.id))?.paperId)); else if (c.kind === 'anno') out.add((await db.files.get(c.id.slice(0, 36)))?.paperId ?? '');
  return out;
}

/** 다른 기기가 '이 기기에만 보관'으로 바꾼 것을 이 기기에서도 지운다. */
async function drop(kind: Kind, id: string) {
  const clear = async (fileId: string) => { await Promise.all([db.bytes.delete(fileId), db.texts.delete(fileId), db.anno.delete(fileId)]); };
  if (kind === 'anno') { await db.anno.delete(id.slice(0, 36)); return; }
  if (kind === 'pairs') { await db.pairs.delete(id); return; }
  if (kind === 'file') await clear(id);
  await db.table(TABLES[kind]).delete(id);
}
async function isKept(kind: Kind, id: string) {
  const r = kind === 'paper' || kind === 'pairs' ? { paperId: id } : kind === 'anno' ? await db.files.get(id.slice(0, 36)) : ((await db.table(TABLES[kind]).get(id)) as Data | undefined);
  const ids = [r?.paperId, (r as Data | undefined)?.from, (r as Data | undefined)?.to].filter(Boolean) as string[];
  return (await db.papers.bulkGet(ids)).some((p) => p?.keepLocal);
}

async function receive(rows: Row[], sent?: Map<string, Change>, cursor?: { user: string; cursor: number }, unsent?: Set<string>) {
  const annos = new Map<string, Row[]>(), pairs = new Set<string>(), live: { fileId: string; text: string }[] = [], now = Date.now();
  await db.transaction('rw', [...Object.values(TABLES), 'pairs', 'anno', 'bytes', 'texts', 'base', 'meta'], async () => {
    const mine = ((await db.meta.get('forgets'))?.value as number[] | undefined) ?? [];
    for (const r of rows) {
      const key = keyOf(r.kind, r.id);
      if (r.data.gone) {
        // 내가 지운 것이 되돌아온 것이면 이 기기의 자료는 그대로 둔다
        if (!sent && !mine.includes(Number(r.data.gone)) && !(await isKept(r.kind, r.id))) {
          // 아직 보내지 못한 표시가 있으면 지우지 않고 이 기기에도 남긴다
          if (r.kind === 'paper' && unsent?.has(r.id)) await db.papers.update(r.id, { keepLocal: true }); else await drop(r.kind, r.id);
        }
        await db.base.delete(key); continue;
      }
      if (r.kind === 'anno') { const f = r.id.slice(0, 36); annos.set(f, [...(annos.get(f) ?? []), r]); continue; }
      if (r.kind === 'pairs') {
        const p = await db.pairs.get(r.id);
        if (!same(p?.file, r.data.file)) { await db.pairs.put({ id: r.id, pairs: p?.pairs ?? [], source: 'file', missing: 0, file: r.data.file as PairFile }); pairs.add(r.id); }
      } else {
        const table = db.table(TABLES[r.kind]), local = (await table.get(r.id)) as Data | undefined, fields = local && toFields(r.kind, local);
        const known = (await db.base.get(key))?.data, wrote = sent?.get(key)?.fields;
        // 방금 보낸 값은 서버의 판단을 따른다. 보낸 뒤에 또 고친 것만 남긴다.
        const next = fromFields(r.kind, r.id, merge(fields, wrote ? { ...known, ...wrote } : known, r.data), local);
        if (!fields || !same(toFields(r.kind, next), fields)) await table.put(next);
        // 다른 기기에서 원문과 번역을 묶거나 풀었으면, 이 기기에서 읽은 글과 표시도 옮기고 짝을 다시 맞춘다
        if (r.kind === 'file' && local && local.paperId !== next.paperId) {
          const to = String(next.paperId);
          await db.texts.where('id').equals(r.id).modify({ paperId: to }); await db.marks.where('fileId').equals(r.id).modify({ paperId: to, updatedAt: now });
          pairs.add(to);
        }
      }
      await db.base.put({ key, data: r.data });
    }

    for (const [fileId, list] of annos) {
      const saved = await db.anno.get(fileId), first = list[0].data as unknown as Snapshot;
      const snap: Snapshot = saved ? (JSON.parse(saved.snapshot) as Snapshot) : { format: first.format, version: first.version, base: first.base, records: [], resources: {} };
      const at = new Map(snap.records.map((r) => [encodeSyncKey(r.key as SyncKey), r])), changed: AnnoRecord[] = [];
      for (const r of list) {
        const k = r.id.slice(37), record = r.data.record as AnnoRecord, local = at.get(k), base = (await db.base.get(keyOf('anno', r.id)))?.data.record as AnnoRecord | undefined;
        // 방금 보낸 것이 그대로 돌아왔으면 겹친 변경이 아니다. 보낸 뒤에 더 고친 것이 이어진다.
        const mine = sent?.get(keyOf('anno', r.id))?.record?.record as AnnoRecord | undefined, echo = !!mine && newer(mine, record) === 0;
        const s = settle(local, echo ? record : base, record);
        Object.assign(snap.resources, r.data.resources);
        if (!local || newer(local, s.record) !== 0) { at.set(k, s.record); changed.push(s.record); }
        if (s.clash) {
          const mark = await db.marks.get(`${fileId}:${k}`), d = s.record.data;
          if (mark) await db.marks.put({ ...mark, memo: String(d?.contents ?? ''), kind: mark.subtype === 'highlight' ? kindFromColor(d?.color as string) : mark.kind, deletedAt: d ? undefined : now, updatedAt: now });
          if (s.lost && mark) await db.past.put({ id: uid(), paperId: mark.paperId, markId: mark.id, memo: s.lost, updatedAt: now });
        }
        await db.base.put({ key: keyOf('anno', r.id), data: r.data });
      }
      if (!changed.length) continue;
      await db.anno.put({ id: fileId, snapshot: JSON.stringify({ ...snap, records: [...at.values()] }), updatedAt: Math.max(now, (saved?.updatedAt ?? 0) + 1) });
      live.push({ fileId, text: JSON.stringify({ ...snap, records: changed }) });
    }
    if (cursor) await db.meta.put({ key: 'sync', value: { ...cursor, at: now } });
  });
  // 열려 있는 PDF에는 바로 보이게 한다
  for (const { fileId, text } of live) await handleOf(fileId)?.sync.apply(await readSnapshot(text));
  for (const id of pairs) await makePairs(id);
}

// ── 주고받기 ──────────────────────────────────────────────────

const rpc = async <T,>(name: string, args: object): Promise<T> => { const { data, error } = await client!.rpc(name, args); if (error) throw error; return data as T; };

let asked = 0;
/** 예전 schema.sql만 실행한 서버에는 이 함수가 없다. */
async function accepts() { try { return (await rpc<string[]>('kinds', {})).includes('ask'); } catch (e) { if ((e as { code?: string }).code === 'PGRST202') return false; throw e; } }

async function exchange(me: string) {
  let meta = (await db.meta.get('sync'))?.value as { user: string; cursor: number } | undefined;
  if (meta?.user !== me) {
    // 다른 계정으로 바뀌면 맞춘 기록을 버리고 처음부터 맞춘다. 이 기기의 자료는 그대로다.
    await db.transaction('rw', db.base, db.anno, db.meta, async () => { await db.base.clear(); await db.anno.toCollection().modify({ synced: undefined }); await db.meta.clear(); });
    meta = { user: me, cursor: 0 };
  }
  // 받게 되면 처음부터 다시 받는다. 예전 판의 앱이 모르고 지나친 기록이 있을 수 있다.
  if (!(await hasAi()) && Date.now() - asked > 60_000) { asked = Date.now(); if (await accepts()) { await db.meta.put({ key: 'kinds', value: true }); meta = { user: me, cursor: 0 }; } }
  set({ ai: await hasAi() });
  const rows: Row[] = [];
  let last = meta.cursor;
  for (;;) { const page = await rpc<{ rows: Row[]; last: number }>('pull', { since: last, lim: 500 }); rows.push(...page.rows); last = page.last; if (page.rows.length < 500) break; }
  await receive(rows, undefined, { user: me, cursor: last }, rows.some((r) => r.data.gone) ? await papersOf(await collect()) : undefined);

  for (let i = 0; i < 200; i++) {
    const all = await collect();
    set({ pending: count(all) });
    if (!all.length) break;
    const batch: Change[] = [];
    let size = 0;
    for (const c of all) { size += JSON.stringify(c).length; if (batch.length && (batch.length >= 200 || size > 900_000)) break; batch.push(c); }
    const forgets = batch.filter((c) => c.forget);
    if (forgets.length) { const old = ((await db.meta.get('forgets'))?.value as number[] | undefined) ?? []; await db.meta.put({ key: 'forgets', value: [...old, forgets[0].forget!].slice(-100) }); }
    await receive(await rpc<Row[]>('push', { changes: batch }), new Map(batch.map((c) => [keyOf(c.kind, c.id), c])));
    // 서버에 없던 것을 지우라고 하면 돌아오는 것이 없다
    await db.base.bulkDelete(forgets.map((c) => keyOf(c.kind, c.id)));
  }
}
const count = (changes: Change[]) => { const n = changes.filter((c) => c.kind !== 'anno').length; return n || changes.length; };

// ── PDF 파일 ──────────────────────────────────────────────────

const wanted: string[] = [];
const place = (f: { sha256: string }) => `${user!.id}/${f.sha256}.pdf`;

async function files() {
  const papers = alive(await db.papers.toArray()).filter((p) => !p.keepLocal).sort((a, b) => (b.openedAt ?? b.createdAt) - (a.openedAt ?? a.createdAt));
  const all = alive(await db.files.toArray()), have = new Set((await db.bytes.toCollection().primaryKeys()) as string[]), up = new Set(((await db.meta.toCollection().primaryKeys()) as string[]).filter((k) => k.startsWith('up:')));
  for (const f of all.filter((x) => papers.some((p) => p.id === x.paperId) && have.has(x.id) && !up.has(`up:${x.sha256}`))) {
    const saved = await db.bytes.get(f.id);
    if (!saved) continue;
    const { error } = await client!.storage.from(BUCKET).upload(place(f), new Blob([saved.bytes], { type: 'application/pdf' }), { contentType: 'application/pdf' });
    const x = error as { statusCode?: string; message: string } | null;
    if (x && x.statusCode !== '409' && !/exist/i.test(x.message)) {
      if (x.statusCode !== '413' && !/size|large/i.test(x.message)) throw x;
      set({ error: `‘${f.name}’은 50MB가 넘어 다른 기기로 보내지 못했습니다.` });
    }
    await db.meta.put({ key: `up:${f.sha256}`, value: x ? 'big' : 'done' });
  }
  const recent = new Set(papers.slice(0, RECENT).map((p) => p.id)), order = papers.map((p) => p.id);
  const missing = all.filter((f) => !have.has(f.id) && (recent.has(f.paperId) || wanted.includes(f.id))).sort((a, b) => Number(wanted.includes(b.id)) - Number(wanted.includes(a.id)) || order.indexOf(a.paperId) - order.indexOf(b.paperId));
  for (const f of missing) { await download(f); if (wanted.some((id) => !have.has(id) && id !== f.id)) break; }
}
async function download(f: PdfFile) {
  const { data, error } = await client!.storage.from(BUCKET).download(place(f));
  if (error || !data) { if (/fetch|network|load failed/i.test(error?.message ?? '')) throw error; return; } // 보내는 기기가 아직 올리지 않았다. 다음에 다시 받는다.
  const bytes = await data.arrayBuffer();
  if ((await sha256(bytes)) !== f.sha256) { console.error('받은 PDF가 원래 파일과 다릅니다.', f.name); return; }
  await storePdf(f, bytes);
  await db.meta.put({ key: `up:${f.sha256}`, value: 'done' });
  const i = wanted.indexOf(f.id); if (i >= 0) wanted.splice(i, 1);
}
/** 지금 열려는 PDF를 먼저 받는다. */
export function want(fileId: string) { if (!wanted.includes(fileId)) wanted.push(fileId); void round(true); }

/** '이 기기에만 보관'을 켜고 끈다. 켜면 서버와 다른 기기에서 지운다. */
export async function setKeepLocal(paperId: string, on: boolean) {
  const own = await db.files.where('paperId').equals(paperId).toArray(), now = Date.now();
  await db.transaction('rw', [db.papers, db.files, db.marks, db.links, db.past, db.anno, db.summaries, db.talks], async () => {
    // 다시 맞출 때는 지금 시각으로 보내야 서버가 받아들인다
    await db.papers.update(paperId, { keepLocal: on, updatedAt: now });
    await db.files.where('paperId').equals(paperId).modify({ updatedAt: now }); await db.marks.where('paperId').equals(paperId).modify({ updatedAt: now });
    await db.links.filter((l) => l.from === paperId || l.to === paperId).modify({ updatedAt: now }); await db.past.where('paperId').equals(paperId).modify({ updatedAt: now });
    for (const t of [db.summaries, db.talks]) await t.where('id').equals(paperId).modify({ updatedAt: now });
    await db.anno.where('id').anyOf(own.map((f) => f.id)).modify({ synced: undefined });
  });
  if (on) {
    await db.meta.bulkDelete(own.map((f) => `up:${f.sha256}`));
    if (user && own.length) await db.meta.put({ key: `rm:${paperId}`, value: own.map((f) => f.sha256) });
  } else await db.meta.delete(`rm:${paperId}`);
  void round(true);
}
async function removals() {
  for (const m of await db.meta.where('key').startsWith('rm:').toArray()) {
    const { error } = await client!.storage.from(BUCKET).remove((m.value as string[]).map((s) => place({ sha256: s })));
    if (error) throw error;
    await db.meta.delete(m.key);
  }
}

// ── 언제 맞추는가 ─────────────────────────────────────────────

/** Mac의 답을 기다리는 동안은 더 자주 살핀다. Mac이 꺼져 있을 수 있으니 오래 기다리면 느긋해진다. */
const waits = async () => (await db.asks.where('state').anyOf('wait', 'work').toArray()).some((a) => Date.now() - Math.max(a.at, a.beat ?? 0) < 300_000);
let hurry = false, tick = 0;
let running: Promise<void> | null = null, again = false, soon: ReturnType<typeof setTimeout> | undefined;

/** 한 번에 하나만 돈다. force가 아니면 보낼 것이 있을 때만 서버에 묻는다. */
export function round(force = false): Promise<void> {
  if (running) { again ||= force; return running; }
  running = (async () => {
    if (!client || !user) { if (client) set({ pending: count(await collect()) }); return; }
    const me = user.id;
    try {
      const pending = count(await collect());
      set({ pending });
      if (!force && !pending) return;
      set({ busy: true });
      const work = async () => { await exchange(me); set({ offline: false, error: '', at: Date.now() }); await removals(); await files(); };
      // 같은 기기에서 두 창을 열어도 한 창만 주고받는다
      await (navigator.locks ? navigator.locks.request('paper-notes-sync', work) : work());
    } catch (e) {
      const x = explain(e);
      if (!x.offline) console.error('동기화하지 못했습니다.', e);
      set({ offline: x.offline, error: x.offline ? '' : x.text });
    } finally { set({ busy: false }); hurry = await waits(); }
  })().catch((e) => console.error(e)).finally(() => { running = null; if (again) { again = false; void round(true); } });
  return running;
}

let opened = '', made: SupabaseClient | null = null;
/** 주소가 같으면 하나만 만들어 쓴다. 로그인 정보는 이 기기에 저장되고 스스로 갱신된다. */
async function connect(c: Config): Promise<SupabaseClient> {
  if (made && opened === c.url + c.key) return made;
  const { createClient } = await import('@supabase/supabase-js');
  const next = createClient(c.url, c.key, { auth: { storageKey: 'paper-notes-auth', detectSessionInUrl: false } });
  next.auth.onAuthStateChange((event, session) => {
    if (next !== client) return;
    if (event === 'SIGNED_OUT') { user = null; set({ phase: 'out', email: '' }); } else if (session?.user) { user = session.user; set({ phase: 'on', email: user.email ?? '' }); }
  });
  opened = c.url + c.key; made = next;
  return next;
}
let watching = false;
function watch() {
  if (watching) return;
  watching = true;
  Dexie.on('storagemutated', (parts) => {
    if (!Object.keys(parts).some((k) => WATCH.some((t) => k.startsWith(`idb://${db.name}/${t}/`)))) return;
    clearTimeout(soon); soon = setTimeout(() => void round(), 1200);
  });
  setInterval(() => { if (document.visibilityState === 'visible' && (hurry || ++tick % 5 === 0)) void round(true); }, 1600);
  for (const e of ['online', 'focus']) addEventListener(e, () => void round(true));
  addEventListener('offline', () => set({ offline: true }));
  document.addEventListener('visibilitychange', () => void round(document.visibilityState === 'visible'));
}

export async function startSync() {
  const c = config();
  if (!c) return;
  client = await connect(c);
  user = (await client.auth.getSession()).data.session?.user ?? null;
  const at = ((await db.meta.get('sync'))?.value as { at?: number } | undefined)?.at ?? 0;
  set({ phase: user ? 'on' : 'out', email: user?.email ?? '', at, ai: await hasAi() });
  watch();
  void round(true);
}

/** 로그인한다. 실패하면 사람이 읽을 이유를 돌려준다. */
export async function signIn(c: Config, email: string, password: string): Promise<string> {
  let next: SupabaseClient;
  try { new URL(c.url); next = await connect(c); } catch { return '프로젝트 주소가 맞지 않습니다. https://로 시작하는 주소를 넣어 주세요.'; }
  const { data, error } = await next.auth.signInWithPassword({ email, password });
  if (error) { const x = explain(error); return x.offline ? '서버에 연결하지 못했습니다. 프로젝트 주소와 인터넷 연결을 확인해 주세요.' : x.text; }
  if (!isBuilt) localStorage.setItem('supabase', JSON.stringify(c));
  client = next; user = data.user;
  set({ phase: 'on', email: data.user.email ?? '', error: '', offline: false });
  watch();
  await round(true);
  return '';
}
/** 로그아웃해도 이 기기의 자료는 남는다. */
export async function signOut() { await client?.auth.signOut({ scope: 'local' }); user = null; set({ phase: client ? 'out' : 'off', email: '', error: '' }); }

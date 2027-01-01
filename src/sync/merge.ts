/** 서버와 주고받는 기록. 화면이나 저장소와 무관한 규칙만 둔다. */
export type Kind = 'paper' | 'file' | 'folder' | 'mark' | 'link' | 'pairs' | 'anno' | 'past' | 'summary' | 'talk' | 'ask';
export type Data = Record<string, unknown>;
export type Row = { kind: Kind; id: string; data: Data; rev: number };
export type Change = { kind: Kind; id: string; fields?: Data; at?: Record<string, number>; record?: Data; forget?: number };

const isObject = (v: unknown): v is Data => typeof v === 'object' && v !== null && !Array.isArray(v);
/** 빠진 값과 null은 같은 뜻으로 본다. */
export function same(a: unknown, b: unknown): boolean {
  if (a === b || (a ?? null) === (b ?? null)) return true;
  if (Array.isArray(a) && Array.isArray(b)) return a.length === b.length && a.every((x, i) => same(x, b[i]));
  if (isObject(a) && isObject(b)) return [...new Set([...Object.keys(a), ...Object.keys(b)])].every((k) => same(a[k], b[k]));
  return false;
}

/** 이 기기에서만 쓰는 항목. 읽던 쪽은 기기마다 따로 보낸다(place:기기). */
const LOCAL: Partial<Record<Kind, string[]>> = { paper: ['id', 'page', 'places', 'keepLocal'], file: ['id', 'cover'] };

export function toFields(kind: Kind, record: Data): Data {
  const skip = LOCAL[kind] ?? ['id'], out: Data = {};
  for (const [k, v] of Object.entries(record)) if (!skip.includes(k) && v !== undefined) out[k] = v;
  if (kind === 'paper') for (const [device, place] of Object.entries((record.places as Data | undefined) ?? {})) out[`place:${device}`] = place;
  return out;
}
/** 받은 항목을 이 기기의 기록에 얹는다. */
export function fromFields(kind: Kind, id: string, data: Data, local?: Data): Data {
  const out: Data = { ...(kind === 'paper' ? { page: { en: 0, ko: 0 } } : {}), ...local, id };
  const places: Data = {};
  for (const [k, v] of Object.entries(data)) {
    if (k.startsWith('place:')) { if (v) places[k.slice(6)] = v; } else if (v === null && k === 'deletedAt') delete out[k]; else out[k] = v;
  }
  if (kind === 'paper') out.places = places;
  return out;
}

/** 마지막으로 맞춘 뒤 이 기기에서 바뀐 항목. 고친 시각만 달라진 것은 변경으로 치지 않는다. */
export function diff(local: Data, base: Data | undefined): Data | null {
  const out: Data = {};
  for (const k of new Set([...Object.keys(local), ...Object.keys(base ?? {})])) if (k !== 'updatedAt' && k !== 'gone' && !same(local[k], base?.[k])) out[k] = local[k] ?? null;
  if (!Object.keys(out).length) return null;
  if (local.updatedAt) out.updatedAt = local.updatedAt;
  return out;
}
export function stamps(fields: Data, now: number): Record<string, number> {
  const all = Number(fields.updatedAt) || now;
  return Object.fromEntries(Object.entries(fields).map(([k, v]) => [k, k.startsWith('place:') ? Number((v as Data | null)?.at) || now : k === 'openedAt' ? Number(v) || now : all]));
}
/** 서버의 값에, 아직 보내지 않은 이 기기의 변경을 얹는다. */
export function merge(local: Data | undefined, base: Data | undefined, server: Data): Data {
  if (!local) return server;
  // 처음 만나는 기록이 양쪽에 다 있으면 나중에 고친 쪽을 따른다
  if (!base) return Number(local.updatedAt ?? 0) > Number(server.updatedAt ?? 0) ? { ...server, ...local } : { ...local, ...server };
  return { ...server, ...diff(local, base) };
}

/** PDF 엔진이 주석마다 만드는 기록. data가 null이면 지운 것이다. */
export type AnnoRecord = { key: unknown; rev: { n: number; session: string }; data: Data | null; resources: Record<string, string>; [k: string]: unknown };
export const newer = (a: AnnoRecord, b: AnnoRecord) => a.rev.n - b.rev.n || (a.rev.session < b.rev.session ? -1 : a.rev.session > b.rev.session ? 1 : 0);
export type Settled = { record: AnnoRecord; /** 두 기기의 변경이 겹쳐서 새로 정했다 */ clash: boolean; /** 밀려난 메모 */ lost?: string };

/** 같은 주석의 두 기록에서 남길 것을 정한다. */
export function settle(local: AnnoRecord | undefined, base: AnnoRecord | undefined, server: AnnoRecord): Settled {
  if (!local) return { record: server, clash: false };
  const order = newer(local, server);
  if (!order) return { record: server, clash: false };
  const touched = !base || newer(local, base) !== 0, theirs = !base || newer(server, base) !== 0;
  if (!touched || !theirs) return { record: order > 0 ? local : server, clash: false };
  const content = (r: AnnoRecord) => (r.data ? { ...r.data, modifiedAt: null } : null);
  if (same(content(local), content(server))) return { record: order > 0 ? local : server, clash: false };
  // 한쪽이 지웠으면 고친 쪽을 살리고, 둘 다 고쳤으면 나중에 고친 쪽을 남긴다
  const time = (r: AnnoRecord) => Date.parse(String(r.data?.modifiedAt ?? '')) || 0;
  const mine = !server.data ? true : !local.data ? false : time(local) !== time(server) ? time(local) > time(server) : order > 0;
  const win = mine ? local : server, lose = mine ? server : local, memo = String(lose.data?.contents ?? '').trim();
  return {
    record: { ...win, rev: { n: Math.max(local.rev.n, server.rev.n) + 1, session: win.rev.session } }, clash: true,
    ...(memo && memo !== String(win.data?.contents ?? '').trim() ? { lost: memo } : {}),
  };
}

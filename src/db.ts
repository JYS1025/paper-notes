import Dexie, { type EntityTable } from 'dexie';
import type { Kind } from './lib/kinds.ts';
import type { Pair, PairFile } from './lib/align.ts';
import type { Ask } from './lib/ai.ts';
import type { Data } from './sync/merge.ts';
import type { Section, Sentence } from './lib/sentences.ts';

export type Lang = 'en' | 'ko';
export type Status = 'todo' | 'reading' | 'done';

/** 모든 기록에 고친 시각과 삭제 표시를 둔다. 나중에 서버와 맞출 때 이 두 값으로 비교한다. */
type Synced = { id: string; updatedAt: number; deletedAt?: number };

export type Paper = Synced & {
  title: string; authors: string; year: string; status: Status; folderIds: string[];
  lang: Lang; page: Record<Lang, number>; createdAt: number; openedAt?: number;
  /** 기기마다 읽던 자리 */
  places?: Record<string, Place>;
  /** 이 기기에만 보관하고 서버에 보내지 않는다 */
  keepLocal?: boolean;
};
export type Place = { name: string; lang: Lang; page: number; at: number };
export type PdfFile = Synced & { paperId: string; lang: Lang; name: string; sha256: string; pages: number; createdAt: number; cover?: Blob | null };
export type FileBytes = { id: string; bytes: ArrayBuffer };
export type Folder = Synced & { name: string; parentId: string | null; order: number };
/** 칠한 곳 하나. PDF 안의 주석과 key로 이어진다. */
export type Mark = Synced & {
  paperId: string; fileId: string; lang: Lang; key: string; subtype: string; page: number;
  kind: Kind | null; quote: string; sentences: number[]; memo: string; y: number; createdAt: number;
};
export type FileText = { id: string; paperId: string; sentences: Sentence[]; sections?: Section[]; /** 문장을 나눈 규칙의 판 */ v?: number };
export type PaperPairs = { id: string; pairs: Pair[]; source: 'file' | 'guess'; missing: number; /** 번역 세션이 만든 짝 파일. 문장을 다시 나눠도 여기서 다시 맞춘다. */ file?: PairFile };
export type AnnoState = { id: string; snapshot: string; updatedAt: number; /** 여기까지 서버와 맞췄다 */ synced?: number };
/** 다른 기기의 변경에 밀려난 메모. 30일 동안 되돌릴 수 있다. */
export type Past = { id: string; paperId: string; markId: string; memo: string; updatedAt: number };
export type Relation = 'support' | 'extend' | 'contrast' | 'same' | 'cite';
export type Link = Synced & { from: string; to: string; relation: Relation; reason: string; by: 'me' | 'ai' };

export type AiRecord = Data & { id: string; paperId: string; updatedAt: number };

export const db = new Dexie('paper-notes') as Dexie & {
  papers: EntityTable<Paper, 'id'>; files: EntityTable<PdfFile, 'id'>; bytes: EntityTable<FileBytes, 'id'>;
  folders: EntityTable<Folder, 'id'>; marks: EntityTable<Mark, 'id'>; texts: EntityTable<FileText, 'id'>;
  pairs: EntityTable<PaperPairs, 'id'>; anno: EntityTable<AnnoState, 'id'>; links: EntityTable<Link, 'id'>;
  past: EntityTable<Past, 'id'>; base: EntityTable<{ key: string; data: Data }, 'key'>; meta: EntityTable<{ key: string; value: unknown }, 'key'>;
  /** AI 요약과 대화. 번호는 논문의 것이다. 모양은 lib/ai.ts에 있다. */
  summaries: EntityTable<AiRecord, 'id'>; talks: EntityTable<AiRecord, 'id'>; asks: EntityTable<Ask, 'id'>;
};
db.version(1).stores({
  papers: 'id, status, updatedAt, *folderIds', files: 'id, paperId, sha256', bytes: 'id', folders: 'id, parentId',
  marks: 'id, paperId, fileId', texts: 'id, paperId', pairs: 'id', anno: 'id', links: 'id, from, to',
});
// base는 서버와 마지막으로 맞춘 값이다. 지금 값과 견주면 보낼 것이 나온다.
db.version(2).stores({ past: 'id, paperId, markId', base: 'key', meta: 'key' });
db.version(3).stores({ summaries: 'id', talks: 'id', asks: 'id, state' });

export const uid = () => crypto.randomUUID();
export const alive = <T extends { deletedAt?: number }>(list: T[]) => list.filter((x) => !x.deletedAt);

export async function patch<T extends 'papers' | 'folders' | 'marks' | 'links'>(table: T, id: string, change: object) {
  await db.table(table).update(id, { ...change, updatedAt: Date.now() });
}

export async function sha256(bytes: ArrayBuffer): Promise<string> {
  const d = await crypto.subtle.digest('SHA-256', bytes);
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

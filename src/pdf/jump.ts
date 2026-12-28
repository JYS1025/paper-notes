import type { Mark } from '../db';

/** 다른 창에서 PDF의 한 대목으로 보내는 요청. PDF가 아직 열리는 중이면 열린 뒤에 처리한다. */
export type Jump = { fileId: string; sentences?: number[]; page?: number; y?: number; flash?: boolean };
const waiting = new Map<string, Jump>(), listeners = new Map<string, (j: Jump) => void>();

export function jump(j: Jump) {
  const f = listeners.get(j.fileId);
  if (f) f(j); else waiting.set(j.fileId, j);
}
export const jumpToMark = (m: Mark) => jump({ fileId: m.fileId, sentences: m.sentences, page: m.page, y: m.y, flash: true });
export function onJump(fileId: string, f: (j: Jump) => void) {
  listeners.set(fileId, f);
  const w = waiting.get(fileId);
  if (w) { waiting.delete(fileId); f(w); }
  return () => { if (listeners.get(fileId) === f) listeners.delete(fileId); };
}

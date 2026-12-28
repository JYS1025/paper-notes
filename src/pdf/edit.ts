import type { useAnnotation } from '@embedpdf/react/annotation';
import type { Mark } from '../db';
import { KINDS, type Kind } from '../lib/kinds';
import { refOfMark } from './marks';

/** 열린 문서마다의 주석 편집기. 여기를 거쳐야 실행 취소에 함께 기록된다. */
export const editors = new Map<string, ReturnType<typeof useAnnotation>>();

async function target(m: Mark) {
  const ref = await refOfMark(m), editor = editors.get(m.fileId);
  if (!ref || !editor) throw new Error('이 표시가 있는 PDF가 열려 있지 않습니다.');
  return { ref, editor };
}
export async function setMemo(m: Mark, contents: string) { const t = await target(m); await t.editor.update(t.ref, { contents }); }
export async function setKind(m: Mark, kind: Kind) { const t = await target(m); await t.editor.update(t.ref, { color: KINDS.find((k) => k.id === kind)!.color }); }
export async function removeMark(m: Mark) { const t = await target(m); await t.editor.delete(t.ref); }

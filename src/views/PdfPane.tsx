import { AnnotationLayer, AnnotationMenu, useAnnotation, useAnnotationEvent, useAnnotationList, useAnnotationState } from '@embedpdf/react/annotation';
import { useHistory } from '@embedpdf/react/history';
import { useInteraction, useInteractionState } from '@embedpdf/react/interaction';
import { LinkLayer } from '@embedpdf/react/link';
import { RenderLayer } from '@embedpdf/react/render';
import { DocumentGate, DocumentScope, usePage, usePageList } from '@embedpdf/react/runtime';
import { copySelection, SelectionClipboard, SelectionHandles, SelectionLayer, SelectionMenu, useSelection } from '@embedpdf/react/selection';
import { SearchLayer } from '@embedpdf/react/search';
import { Stage, useStage, useStageState } from '@embedpdf/react/stage';
import { Copy, Eraser, Highlighter, MessageCircleQuestionMark, MessageSquare, MessageSquarePlus, MousePointer2, NotebookText, Pencil, Redo2, Trash2, Underline, Undo2, ZoomIn, ZoomOut } from 'lucide-react';
import { useCallback, useEffect, useRef, useState } from 'react';
import { alive, db, type Mark, type PaperPairs, type PdfFile } from '../db';
import { counterpart } from '../lib/align';
import { KINDS, kindFromColor, type Kind } from '../lib/kinds';
import { pieces, type Sentence } from '../lib/sentences';
import { keepAnnotations } from '../pdf/engine';
import { sentenceRects, type Rect } from '../pdf/geometry';
import { onJump, type Jump } from '../pdf/jump';
import { editors } from '../pdf/edit';
import { syncMarks } from '../pdf/marks';
import { device } from '../sync/device';
import { mod, toast, useLive } from '../ui/kit';

const place = (r: { x: number; y: number; width: number; height: number }) => ({ left: r.x, top: r.y, width: r.width, height: r.height });

type Shared = { file: PdfFile; roomy?: boolean; onPage?: (page: number) => void; onOpenNote?: (key: string) => void; /** 고른 글을 두고 AI에 묻기 */ onAsk?: (text: string) => void; tools: boolean };

/** 화면에 보이지 않아도 주석을 저장하고 핵심 노트 기록과 맞춘다. */
export function Keeper({ file }: { file: PdfFile }) {
  return <DocumentScope id={file.id}><DocumentGate><Keep file={file} /></DocumentGate></DocumentScope>;
}
function Keep({ file }: { file: PdfFile }) {
  const annotation = useAnnotation(), loaded = useAnnotationState((s) => s.status === 'ready'), list = useAnnotationList();
  const [ready, setReady] = useState(false);
  useEffect(() => {
    if (!loaded) return;
    let gone = false, stop: (() => Promise<void>) | undefined;
    keepAnnotations(file.id).then((s) => { if (gone) void s(); else { stop = s; setReady(true); } }, (e) => console.error('주석을 불러오지 못했습니다.', e));
    return () => { gone = true; void stop?.(); };
  }, [loaded, file.id]);
  useEffect(() => { editors.set(file.id, annotation); return () => { if (editors.get(file.id) === annotation) editors.delete(file.id); }; }, [file.id, annotation]);
  const update = useCallback(() => { if (ready) void syncMarks(file, annotation.list()); }, [ready, file, annotation]);
  useEffect(update, [update, list]);
  useAnnotationEvent((a) => a.onCreated, update);
  useAnnotationEvent((a) => a.onUpdated, update);
  useAnnotationEvent((a) => a.onDeleted, update);
  return null;
}

export function PdfPane(props: Shared) {
  return (
    <DocumentScope id={props.file.id}>
      <DocumentGate fallback={<div className="wait">PDF를 여는 중</div>} locked={() => <div className="wait">암호가 걸린 PDF입니다.</div>} error={(d) => <div className="wait">PDF를 열지 못했습니다. {d.error.message}</div>}>
        <Inner {...props} />
      </DocumentGate>
    </DocumentScope>
  );
}

function Inner({ file, onPage, onOpenNote, onAsk, tools, roomy }: Shared) {
  const host = useRef<HTMLDivElement>(null), stage = useStage(), pages = usePageList();
  const { currentPageIndex, pageCount } = useStageState();
  // 유리 막대가 첫 쪽의 글을 가리지 않게 위쪽을 비워 둔다
  useEffect(() => { stage.updateSettings({ padding: { top: tools ? (roomy ? 112 : 76) : 16, right: 16, bottom: tools ? 90 : 24, left: 16 } }); }, [stage, tools, roomy]);
  const [flash, setFlash] = useState<{ page: number; rects: Rect[]; id: number } | null>(null);

  useEffect(() => onJump(file.id, (j: Jump) => {
    void (async () => {
      const all = (await db.texts.get(file.id))?.sentences ?? [], want = (j.sentences ?? []).map((n) => all[n]).filter(Boolean);
      const parts = want.flatMap(pieces), spots = (await Promise.all(parts.map((s) => sentenceRects(file.id, s)))).filter((x) => x !== null);
      const index = parts.find((p) => p.page === j.page)?.page ?? want[0]?.page ?? j.page ?? 0, ref = pages[index]?.ref;
      if (!ref) return;
      if (!want.length && j.y === undefined) { stage.goToPage(ref); return; }
      const rects = spots.filter((s) => s.page.objectNumber === ref.objectNumber).flatMap((s) => s.rects);
      const top = rects.length ? Math.min(...rects.map((r) => r.y)) : (j.y ?? 0);
      stage.reveal(ref, { rect: rects[0] ?? { x: 40, y: top, width: 60, height: 20 }, align: { y: 0.28 }, zoom: 'keep' });
      if (j.flash && rects.length) setFlash({ page: ref.objectNumber, rects, id: Date.now() });
    })();
  }), [file.id, stage, pages]);

  const first = useRef(true);
  useEffect(() => {
    if (first.current) {
      first.current = false;
      void db.papers.get(file.paperId).then((p) => { const at = p?.page[file.lang]; if (at) stage.goToPage(at); });
      return;
    }
    const id = setTimeout(async () => { const p = await db.papers.get(file.paperId); if (p) await db.papers.update(p.id, { page: { ...p.page, [file.lang]: currentPageIndex }, places: { ...p.places, [device.id]: { name: device.name, lang: file.lang, page: currentPageIndex, at: Date.now() } } }); }, 600);
    onPage?.(currentPageIndex);
    return () => clearTimeout(id);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [currentPageIndex]);

  return (
    <div className="pdf" ref={host} data-lang={file.lang}>
      <div className="stage"><Stage style={{ width: '100%', height: '100%' }} overlay={<><SelectionMenu><SelectionActions onAsk={onAsk} /></SelectionMenu><SelectionHandles /><AnnotationMenu><MarkActions file={file} onOpenNote={onOpenNote} /></AnnotationMenu></>}>
        {(page) => (
          <>
            <RenderLayer />
            <Mirror file={file} index={page.pageIndex} />
            <SearchLayer />
            <SelectionLayer />
            <LinkLayer />
            <AnnotationLayer />
            {flash?.page === page.ref.objectNumber && flash.rects.map((r, i) => <span key={`${flash.id}-${i}`} className="flash" style={place(page.transform.pageToViewRect(r))} />)}
          </>
        )}
      </Stage></div>
      <SelectionClipboard target={host} />
      <div className="pg glass" aria-live="off">{currentPageIndex + 1} / {pageCount}</div>
      {tools && <><PenRouting host={host} /><Palette /></>}
    </div>
  );
}

/** 다른 언어 PDF에 칠한 문장을 이쪽의 같은 문장에 밑줄로 보여 준다. */
function Mirror({ file, index }: { file: PdfFile; index: number }) {
  const page = usePage();
  const [lines, setLines] = useState<{ rect: Rect; kind: Kind }[]>([]);
  const data = useLive(async () => {
    const [marks, pairs, text] = await Promise.all([db.marks.where('paperId').equals(file.paperId).toArray(), db.pairs.get(file.paperId), db.texts.get(file.id)]);
    return { marks: alive(marks).filter((m) => m.lang !== file.lang && m.kind), pairs, sentences: text?.sentences ?? [] };
  }, [file.id], null as null | { marks: Mark[]; pairs?: PaperPairs; sentences: Sentence[] });
  useEffect(() => {
    let gone = false;
    void (async () => {
      const out: { rect: Rect; kind: Kind }[] = [];
      if (data?.pairs) for (const m of data.marks) for (const n of m.sentences) {
        for (const id of counterpart(data.pairs.pairs, m.lang, n)?.ids ?? []) {
          for (const part of data.sentences[id] ? pieces(data.sentences[id]) : []) if (part.page === index) for (const rect of (await sentenceRects(file.id, part))?.rects ?? []) out.push({ rect, kind: m.kind! });
        }
      }
      if (!gone) setLines(out);
    })();
    return () => { gone = true; };
  }, [data, file.id, index]);
  return <>{lines.map(({ rect, kind }, i) => <span key={i} className="mir" style={{ ...place(page.transform.pageToViewRect(rect)), borderColor: KINDS.find((k) => k.id === kind)!.color }} />)}</>;
}

function SelectionActions({ onAsk }: { onAsk?: (text: string) => void }) {
  const annotation = useAnnotation(), selection = useSelection();
  const mark = async (tool: string, memo = false) => {
    const { annotations } = await annotation.createFromSelection(tool);
    if (memo && annotations[0]) annotation.selection.select([annotations[0].ref]);
  };
  return (
    <div className="pop glass" role="toolbar" aria-label="고른 글">
      <div className="r">
        {KINDS.map((k) => <button key={k.id} type="button" className="kd" onClick={() => void mark(`hl-${k.id}`)}><i style={{ background: k.color }} />{k.name}</button>)}
      </div>
      <div className="r">
        <button type="button" className="kd" onClick={() => void mark('hl-key', true)}><MessageSquarePlus size={16} />칠하고 메모</button>
        <button type="button" className="kd" onClick={() => void mark('underline')}><Underline size={16} />밑줄</button>
        <button type="button" className="kd" onClick={() => void copySelection(selection).then(() => selection.clear(), () => {})}><Copy size={16} />복사</button>
        {onAsk && <button type="button" className="kd" onClick={() => void selection.readText().then((t) => { if (t.trim()) onAsk(t.replace(/\s+/g, ' ').trim()); selection.clear(); }, () => toast({ text: '고른 글을 읽지 못했습니다.' }))}><MessageCircleQuestionMark size={16} />묻기</button>}
      </div>
    </div>
  );
}

/** 표시 하나의 메모와 종류. 창이 닫히면 쓰던 메모를 저장한다. */
function MarkActions({ file, onOpenNote }: { file: PdfFile; onOpenNote?: (key: string) => void }) {
  const annotation = useAnnotation(), selected = useAnnotationState((s) => s.selected), stage = useStage();
  const a = selected.length === 1 ? selected[0] : null;
  // 키보드가 메모 카드를 가리지 않게, 표시한 자리를 남은 화면의 위쪽으로 옮긴다
  useEffect(() => {
    const show = () => { if (a) stage.reveal(a.page, { rect: a.rect, align: { y: 0.34 }, zoom: 'keep' }); };
    addEventListener('keyboard', show); return () => removeEventListener('keyboard', show);
  }, [stage, a]);
  const [text, setText] = useState(a?.contents ?? '');
  const draft = useRef({ text, saved: a?.contents ?? '', ref: a?.ref });
  draft.current.text = text;
  useEffect(() => () => { const d = draft.current; if (d.ref && d.text !== d.saved) void annotation.update(d.ref, { contents: d.text }).catch(() => {}); }, [annotation]);
  if (!a) return <div className="pop glass"><button type="button" className="kd" onClick={() => void annotation.selection.delete()}><Trash2 size={16} />삭제</button></div>;
  const kind = a.subtype === 'highlight' ? kindFromColor(a.color) : null;
  const save = () => { const d = draft.current; if (d.text !== d.saved) { d.saved = d.text; void annotation.update(a.ref, { contents: d.text }); } };
  return (
    <div className="pop glass" style={{ width: 300 }} onKeyDown={(e) => { if (e.key === 'Escape') { save(); annotation.selection.clear(); } e.stopPropagation(); }}>
      {a.subtype === 'highlight' && <div className="r">{KINDS.map((k) => <button key={k.id} type="button" className="kd" aria-pressed={k.id === kind} onClick={() => void annotation.update(a.ref, { color: k.color })}><i style={{ background: k.color }} />{k.name}</button>)}</div>}
      <textarea className="field" autoFocus={!a.contents} value={text} placeholder="메모" aria-label="메모" onChange={(e) => setText(e.target.value)} onBlur={save} />
      <div className="r">
        {onOpenNote && <button type="button" className="kd" onClick={async () => { save(); const m = alive(await db.marks.where('fileId').equals(file.id).toArray()).find((x) => Math.abs(x.y - a.rect.y) < 0.5); if (m) onOpenNote(m.id); }}><NotebookText size={16} />노트에서 보기</button>}
        <button type="button" className="kd" style={{ color: 'var(--red)' }} onClick={() => void annotation.delete(a.ref)}><Trash2 size={16} />삭제</button>
      </div>
    </div>
  );
}

let lastKind: Kind = 'key';

/** HIG Apple Pencil: 펜슬은 대는 순간 표시가 된다. 손가락은 어떤 도구를 골랐든 스크롤과 확대에 쓴다.
    펜슬을 쓴 적이 없으면 손가락으로도 그릴 수 있게 둔다. */
function PenRouting({ host }: { host: React.RefObject<HTMLDivElement | null> }) {
  const interaction = useInteraction(), { activeToolId } = useInteractionState();
  const tool = useRef(activeToolId ?? 'pointer');
  tool.current = activeToolId ?? 'pointer';
  useEffect(() => {
    const el = host.current?.querySelector<HTMLElement>('.stage');
    if (!el) return;
    let back: string | null = null, seen = false;
    const down = (e: PointerEvent) => {
      if ((e.target as HTMLElement).closest('.pop,button,textarea')) return;
      if (e.pointerType === 'pen') { seen = true; if (tool.current === 'pointer') { back = 'pointer'; interaction.activateTool(`hl-${lastKind}`); } }
      else if (e.pointerType === 'touch' && seen && back === null && tool.current !== 'pointer') { back = tool.current; interaction.activateTool('pointer'); }
    };
    const up = () => { if (back === null) return; const to = back; back = null; setTimeout(() => interaction.activateTool(to), 60); };
    el.addEventListener('pointerdown', down, true); addEventListener('pointerup', up); addEventListener('pointercancel', up);
    return () => { el.removeEventListener('pointerdown', down, true); removeEventListener('pointerup', up); removeEventListener('pointercancel', up); };
  }, [host, interaction]);
  return null;
}

function Palette() {
  const interaction = useInteraction(), { activeToolId } = useInteractionState(), history = useHistory(), stage = useStage(), annotation = useAnnotation();
  const [kind, setKind] = useState<Kind>('key');
  const list = useAnnotationList({ subtype: 'ink' });
  const tool = activeToolId ?? 'pointer', on = (id: string) => interaction.activateTool(tool === id ? 'pointer' : id);
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if ((e.target as HTMLElement).closest?.('input,textarea,select,[contenteditable]')) return;
      const m = e.metaKey || e.ctrlKey;
      if (m && e.key.toLowerCase() === 'z') { e.preventDefault(); if (e.shiftKey) history.redo(); else history.undo(); }
      else if (m && (e.key === '=' || e.key === '+')) { e.preventDefault(); stage.zoomIn(); }
      else if (m && e.key === '-') { e.preventDefault(); stage.zoomOut(); }
      else if (m && e.key === '0') { e.preventDefault(); stage.fitWidth(); }
      else if (e.key === 'Escape') interaction.activateTool('pointer');
    };
    addEventListener('keydown', key);
    return () => removeEventListener('keydown', key);
  }, [history, interaction, stage]);
  const B = ({ id, name, keys, children, run, disabled }: { id?: string; name: string; keys?: string; children: React.ReactNode; run?: () => void; disabled?: boolean }) => (
    <button type="button" className="ib" aria-label={name} title={keys ? `${name} (${keys})` : name} aria-pressed={id ? tool === id : undefined} disabled={disabled} onClick={run ?? (() => on(id!))}>{children}</button>
  );
  const marking = tool.startsWith('hl-');
  return (
    <div className="pal glass" role="toolbar" aria-label="표시 도구">
      <B id="pointer" name="선택" run={() => interaction.activateTool('pointer')}><MousePointer2 /></B>
      <button type="button" className="ib" aria-label="형광펜" title="형광펜" aria-pressed={marking} onClick={() => interaction.activateTool(marking ? 'pointer' : `hl-${kind}`)}><Highlighter /></button>
      {marking && KINDS.map((k) => <button key={k.id} type="button" className="sw" aria-label={`형광펜 ${k.name}`} title={k.name} aria-pressed={tool === `hl-${k.id}`} onClick={() => { setKind(k.id); lastKind = k.id; interaction.activateTool(`hl-${k.id}`); }}><i style={{ background: k.color }} />{tool === `hl-${k.id}` && k.name}</button>)}
      <B id="underline" name="밑줄"><Underline /></B>
      <B id="note" name="메모"><MessageSquare /></B>
      <B id="ink" name="필기"><Pencil /></B>
      {tool === 'ink' && <B name="마지막 획 지우기" disabled={!list.length} run={() => { const last = list[list.length - 1]; if (last) void annotation.delete(last.ref); }}><Eraser /></B>}
      <hr />
      <B name="실행 취소" keys={`${mod}Z`} run={() => history.undo()}><Undo2 /></B>
      <B name="다시 실행" keys={`⇧${mod}Z`} run={() => history.redo()}><Redo2 /></B>
      <hr className="zm" />
      <B name="축소" keys={`${mod}-`} run={() => stage.zoomOut()}><ZoomOut /></B>
      <B name="확대" keys={`${mod}+`} run={() => stage.zoomIn()}><ZoomIn /></B>
    </div>
  );
}

import { useDocuments, useDocumentsState, Viewer } from '@embedpdf/react/runtime';
import { ChevronLeft, Columns2, Download, Ellipsis, FileDown, Search } from 'lucide-react';
import { useCallback, useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { alive, db, patch, type Folder, type Lang, type Mark, type Paper, type PdfFile } from '../db';
import { locate, type Proof } from '../lib/ai';
import { counterpart } from '../lib/align';
import { toMarkdown } from '../lib/note';
import { engine } from '../pdf/engine';
import { jump, jumpToMark } from '../pdf/jump';
import { go, place, type Route, type Tab } from '../route';
import { device } from '../sync/device';
import { useSync, want } from '../sync/sync';
import { IconButton, Menu, mod, Segmented, toast, useLive, useStored } from '../ui/kit';
import { GraphView, relation } from './Graph';
import { PaperMenu } from './Library';
import { kindName, NoteView, useNote } from './NoteView';
import { plugins } from '../pdf/plugins';
import { FindBar } from './FindBar';
import { PaperNav } from './PaperNav';
import { AskView, SummaryView } from './AiView';
import { Keeper, PdfPane } from './PdfPane';

type PaperRoute = Extract<Route, { view: 'paper' }>;
type Bar = (title: string, trail: React.ReactNode, mid?: React.ReactNode, lead?: React.ReactNode) => React.ReactNode;
type Side = 'note' | 'sum' | 'ask' | 'pdf';

const renameFile = (name: string) => name.replace(/[\\/:*?"<>|]+/g, ' ').trim().slice(0, 120);
export function saveAs(data: BlobPart, name: string, type: string) {
  const u = URL.createObjectURL(new Blob([data], { type })), a = document.createElement('a');
  a.href = u; a.download = name; a.click();
  setTimeout(() => URL.revokeObjectURL(u), 10_000);
}

export function PaperView({ route, bar, slot, onNavigate }: { route: PaperRoute; bar: Bar; slot: HTMLElement | null; onNavigate: () => void }) {
  const data = useLive(async () => {
    const paper = await db.papers.get(route.id);
    return { paper: paper && !paper.deletedAt ? paper : null, files: alive(await db.files.where('paperId').equals(route.id).toArray()).sort((a, b) => a.lang.localeCompare(b.lang)) };
  }, [route.id], null as null | { paper: Paper | null; files: PdfFile[] });
  useEffect(() => { void db.papers.get(route.id).then((p) => { if (p) void db.papers.update(p.id, { openedAt: Date.now(), ...(p.status === 'todo' ? { status: 'reading', updatedAt: Date.now() } : {}) }); }); }, [route.id]);
  if (!data) return bar('', null);
  if (!data.paper || !data.files.length) return <>{bar('', null)}<div className="empty"><div><h3>논문을 찾을 수 없습니다</h3><p>삭제했거나 이 기기에 없는 논문입니다.</p></div></div></>;
  return <Viewer key={route.id} engine={engine} plugins={plugins} fallback={<div className="wait">준비하는 중</div>} renderError={(e) => <div className="wait">PDF 엔진을 시작하지 못했습니다. {String(e)}</div>}><Inside route={route} bar={bar} slot={slot} onNavigate={onNavigate} paper={data.paper} files={data.files} /></Viewer>;
}

function Inside({ route, bar, slot, onNavigate, paper, files }: { route: PaperRoute; bar: Bar; slot: HTMLElement | null; onNavigate: () => void; paper: Paper; files: PdfFile[] }) {
  const documents = useDocuments(), { documents: open } = useDocumentsState();
  const folders = useLive(async () => alive(await db.folders.toArray()).sort((a, b) => a.order - b.order), [], [] as Folder[]);
  const file = files.find((f) => f.lang === paper.lang) ?? files[0], other = files.find((f) => f.id !== file.id);
  const [sp, setSp] = useStored('split', 54), [side, setSide] = useStored<Side>('split-side', 'note'), [follow, setFollow] = useStored('follow', true);
  const [current, setCurrent] = useState(''), [focusMemo, setFocusMemo] = useState('');
  const note = useNote(paper.id), box = useRef<HTMLDivElement>(null), [rows, setRows] = useState(false);
  const [ai, setAi] = useStored<'sum' | 'ask'>('ai-tab', 'sum'), [quote, setQuote] = useState('');
  const [find, setFind] = useState({ open: false, text: '', focus: 0 });
  // 한 논문 안에서 보기를 바꾼 것은 방문 기록에 쌓지 않는다. 브라우저의 뒤로도 논문을 연 곳으로 바로 간다.
  const nav = (tab: Tab, both = false) => go({ view: 'paper', id: paper.id, tab, both }, true), out = place();

  const toRead = () => { if (route.tab !== 'read') nav('read'); };
  const openFind = useRef(() => {});
  openFind.current = () => { toRead(); setFind((f) => ({ ...f, open: true, focus: f.focus + 1 })); };
  useEffect(() => {
    const key = (e: KeyboardEvent) => { if ((e.metaKey || e.ctrlKey) && !e.shiftKey && !e.altKey && e.key.toLowerCase() === 'f' && !e.ctrlKey !== !e.metaKey) { e.preventDefault(); openFind.current(); } };
    addEventListener('keydown', key);
    return () => removeEventListener('keydown', key);
  }, []);

  // 다른 기기에서 넣은 논문은 PDF가 아직 없을 수 있다. 받는 대로 연다.
  const have = useLive(async () => (await Promise.all(files.map(async (f) => ((await db.bytes.where('id').equals(f.id).count()) ? f.id : '')))).filter(Boolean), [files], null as string[] | null);
  const sync = useSync(), missing = have !== null && !have.includes(file.id);
  useEffect(() => { if (have) for (const f of files) if (!have.includes(f.id)) want(f.id); }, [have, files]);

  // 다른 기기에서 더 나중에 읽었으면 그 자리로 갈지 묻는다
  const offered = useRef(false);
  useEffect(() => {
    if (offered.current) return;
    offered.current = true;
    const mine = paper.places?.[device.id]?.at ?? 0, at = Object.entries(paper.places ?? {}).filter(([id]) => id !== device.id).map(([, p]) => p).sort((a, b) => b.at - a.at)[0];
    const to = at && files.find((f) => f.lang === at.lang);
    if (!to || at.at <= mine || at.page < 1 || (at.lang === paper.lang && at.page === paper.page[at.lang])) return;
    toast({ text: `${at.name}에서 ${at.page + 1}쪽까지 읽었습니다.`, action: { name: '이어 읽기', run: () => { if (at.lang !== paper.lang) void patch('papers', paper.id, { lang: at.lang }); jump({ fileId: to.id, page: at.page }); } } });
  }, [paper, files]);

  const asked = useRef(new Set<string>());
  useEffect(() => {
    for (const f of files) {
      if (!have?.includes(f.id) || asked.current.has(f.id)) continue;
      asked.current.add(f.id);
      void db.bytes.get(f.id).then((b) => { if (b) return documents.open({ kind: 'bytes', id: f.id, bytes: new Uint8Array(b.bytes.slice(0)) }, { name: f.name, activate: f.id === file.id }); })
        .catch((e) => console.error('PDF를 열지 못했습니다.', e));
    }
  }, [files, documents, file.id, have]);

  useEffect(() => { const ro = new ResizeObserver(([e]) => setRows(e.contentRect.width < 860)); if (box.current) ro.observe(box.current); return () => ro.disconnect(); }, []);

  const opened = open.filter((d) => d.status === 'ready').map((d) => d.id), reading = route.tab === 'read', both = reading && route.both;

  /** 언어를 바꿔도 보던 문장에서 이어진다. */
  const switchLang = async (lang: Lang) => {
    const to = files.find((f) => f.lang === lang);
    if (!to || to.id === file.id) return;
    const [text, pairs, p] = await Promise.all([db.texts.get(file.id), db.pairs.get(paper.id), db.papers.get(paper.id)]);
    const here = text?.sentences.find((s) => s.page === (p?.page[file.lang] ?? 0));
    let c = null as ReturnType<typeof counterpart>;
    for (let n = here?.n ?? 0; here && !c && n < here.n + 8; n++) c = counterpart(pairs?.pairs ?? [], file.lang, n);
    await patch('papers', paper.id, { lang });
    if (c) jump({ fileId: to.id, sentences: c.ids });
  };

  const pick = (m: Mark) => {
    setCurrent(m.id);
    const at = files.find((f) => f.id === m.fileId);
    if (!both && !reading) nav('read');
    if (at && at.id !== file.id) {
      void db.pairs.get(paper.id).then((p) => { const ids = m.sentences.flatMap((n) => counterpart(p?.pairs ?? [], m.lang, n)?.ids ?? []); if (ids.length) jump({ fileId: file.id, sentences: ids, flash: true }); else { void patch('papers', paper.id, { lang: at.lang }); jumpToMark(m); } });
    } else jumpToMark(m);
  };
  /** AI가 밝힌 근거로 간다. 읽는 PDF가 다른 언어면 짝이 되는 문장으로 간다. */
  const showProofs = async (proofs: Proof[], lang: Lang) => {
    const from = files.find((f) => f.lang === lang) ?? file, [text, pairs] = await Promise.all([db.texts.get(from.id), db.pairs.get(paper.id)]);
    const ids = proofs.map((p) => locate(p, text?.sentences ?? [])?.n).filter((n) => n !== undefined);
    if (!ids.length) { toast({ text: '이 근거가 적힌 문장을 PDF에서 찾지 못했습니다.' }); return; }
    if (!reading) nav('read');
    const there = from.id === file.id ? ids : ids.flatMap((n) => counterpart(pairs?.pairs ?? [], lang, n)?.ids ?? []);
    if (!there.length) await patch('papers', paper.id, { lang });
    jump({ fileId: there.length ? file.id : from.id, sentences: there.length ? there : ids, flash: true });
  };
  /** 고른 대목을 두고 묻는다 */
  const askAbout = (text: string) => { setQuote(text.slice(0, 2000)); setSide('ask'); nav('read', true); };
  const onPage = useCallback((page: number) => {
    if (!follow) return;
    const r = note?.rows.find((x) => x.mark.fileId === file.id && x.mark.page === page);
    if (r) setCurrent(r.mark.id);
  }, [follow, note, file.id]);
  const openNote = (id: string) => { setSide('note'); setCurrent(id); setFocusMemo(''); if (!both) nav('note'); };

  // 나란히 보기에서 새로 칠하면 노트의 그 줄로 가서 메모를 바로 쓸 수 있게 한다
  const seen = useRef<Set<string> | null>(null);
  useEffect(() => {
    if (!note) return;
    const ids = new Set(note.rows.map((r) => r.mark.id)), before = seen.current;
    seen.current = ids;
    if (!before || !both || side !== 'note') return;
    const fresh = note.rows.find((r) => !before.has(r.mark.id) && Date.now() - r.mark.createdAt < 5000);
    if (fresh) { setCurrent(fresh.mark.id); if (matchMedia('(pointer:fine)').matches) setFocusMemo(fresh.mark.id); }
  }, [note, both, side]);

  const exportNote = async () => {
    const links = alive(await db.links.toArray()).filter((l) => l.from === paper.id || l.to === paper.id);
    const list = await Promise.all(links.map(async (l) => ({ relation: relation(l.relation).name, title: (await db.papers.get(l.from === paper.id ? l.to : l.from))?.title ?? '', reason: l.reason })));
    saveAs(toMarkdown(paper.title, note?.rows ?? [], kindName, list), `${renameFile(paper.title)}.md`, 'text/markdown');
  };
  const exportPdf = async () => {
    try { saveAs(new Uint8Array(await documents.download(file.id)), `${renameFile(paper.title)}${file.lang === 'ko' ? ' (번역)' : ''}.pdf`, 'application/pdf'); }
    catch (e) { console.error(e); toast({ text: 'PDF를 내보내지 못했습니다.' }); }
  };

  const drag = (e: React.PointerEvent<HTMLDivElement>) => {
    const el = e.currentTarget, b = box.current!.getBoundingClientRect();
    el.setPointerCapture(e.pointerId);
    const move = (m: PointerEvent) => setSp(Math.min(75, Math.max(25, rows ? ((m.clientY - b.top) / b.height) * 100 : ((m.clientX - b.left) / b.width) * 100)));
    const end = () => { el.removeEventListener('pointermove', move); el.removeEventListener('pointerup', end); el.removeEventListener('pointercancel', end); };
    el.addEventListener('pointermove', move); el.addEventListener('pointerup', end); el.addEventListener('pointercancel', end);
  };

  return (
    <>
      {files.map((f) => opened.includes(f.id) && <Keeper key={f.id} file={f} />)}
      {slot && opened.includes(file.id) && createPortal(<div className="thru" onClick={(e) => { if ((e.target as Element).closest('.toc,.th,.mk')) onNavigate(); }}><PaperNav key={`nav-${file.id}`} file={file} finding={find.open && reading} toRead={toRead} onPick={(m) => { if (m.fileId === file.id) { setCurrent(m.id); toRead(); } else pick(m); }} /></div>, slot)}
      {bar(paper.title, <span className="cap glass">
        <IconButton label="본문 검색" keys={`${mod}F`} aria-pressed={find.open} onClick={() => (find.open ? setFind({ ...find, open: false }) : openFind.current())}><Search /></IconButton>
        <button type="button" className="ib" aria-label="나란히 보기" title="나란히 보기" aria-pressed={both} disabled={route.tab === 'links'} onClick={() => { /* 보던 것이 그대로 옆에 오게 한다 */ if (route.tab === 'ai') setSide(ai); else if (route.tab === 'note') setSide('note'); nav('read', !both); }}><Columns2 /></button>
        <Menu trigger={(o, on) => <IconButton label="내보내기" aria-expanded={on} onClick={o}><FileDown /></IconButton>}>{(close) => <>
          <button onClick={() => { void exportPdf(); close(); }}><Download />표시를 담은 PDF</button><button onClick={() => { void exportNote(); close(); }}><Download />핵심 노트 (Markdown)</button></>}</Menu>
        <PaperMenu paper={paper} files={files} folders={folders} trigger={(o, on) => <IconButton label="논문 메뉴" aria-expanded={on} onClick={o}><Ellipsis /></IconButton>} />
      </span>,
        <Segmented label="보기" value={route.tab} options={[{ id: 'read', name: '읽기' }, { id: 'note', name: '핵심 노트' }, { id: 'ai', name: 'AI' }, { id: 'links', name: '연결' }]} onChange={(t) => nav(t)} />,
        <span className="cap glass"><IconButton label={out.view === 'graph' ? '전체 그래프로' : '라이브러리로'} onClick={() => go(out)}><ChevronLeft /></IconButton></span>)}
      <div ref={box} className={`split${both ? ` two${rows ? ' rows' : ''}` : ''}`} style={{ '--sp': sp } as React.CSSProperties} hidden={route.tab === 'links'}>
        <div className="pane" hidden={!reading}>
          {other && <div className="lang cap glass"><Segmented<Lang> label="읽을 PDF" value={file.lang} options={[{ id: 'en', name: '원문' }, { id: 'ko', name: '번역' }]} onChange={(l) => void switchLang(l)} /></div>}
          {reading && find.open && opened.includes(file.id) && <FindBar key={`find-${file.id}`} file={file} other={other} text={find.text} focus={find.focus} setText={(text) => setFind((f) => ({ ...f, text }))} onClose={() => setFind((f) => ({ ...f, open: false }))} toOther={() => { if (other) void patch('papers', paper.id, { lang: other.lang }); }} />}
          {reading && (opened.includes(file.id) ? <PdfPane key={file.id} file={file} tools roomy={!!other} onPage={onPage} onOpenNote={openNote} onAsk={askAbout} /> : <div className="wait">{!missing ? 'PDF를 여는 중' : sync.phase !== 'on' || sync.offline ? '이 PDF는 아직 이 기기에 없습니다. 연결되면 받습니다.' : 'PDF를 받는 중'}</div>)}
        </div>
        {both && <div className="dv" role="separator" tabIndex={0} aria-label="두 창의 크기 조절" aria-valuenow={Math.round(sp)} aria-orientation={rows ? 'horizontal' : 'vertical'} onPointerDown={drag} onKeyDown={(e) => { const d = { ArrowLeft: -3, ArrowUp: -3, ArrowRight: 3, ArrowDown: 3 }[e.key]; if (d) { e.preventDefault(); setSp(Math.min(75, Math.max(25, sp + d))); } }} />}
        {(both || route.tab === 'note' || route.tab === 'ai') && (
          <div className="pane">
            {both && <div className="ph">
              <Segmented<Side> label="오른쪽에 볼 것" value={side === 'pdf' && !other ? 'note' : side} options={[{ id: 'note', name: '핵심 노트' }, { id: 'sum', name: 'AI 요약' }, { id: 'ask', name: '묻기' }, ...(other ? [{ id: 'pdf' as const, name: other.lang === 'ko' ? '번역 PDF' : '원문 PDF' }] : [])]} onChange={setSide} />
              {side === 'note' && <label className="chk"><input type="checkbox" checked={follow} onChange={(e) => setFollow(e.target.checked)} />스크롤 따라가기</label>}
            </div>}
            {route.tab === 'ai' && <div className="ph"><Segmented label="AI" value={ai} options={[{ id: 'sum', name: 'AI 요약' }, { id: 'ask', name: '묻기' }]} onChange={setAi} /></div>}
            {(both ? side : route.tab === 'ai' ? ai : '') === 'sum' ? <SummaryView paper={paper} files={files} compact={both} onProof={(p, l) => void showProofs(p, l)} /> : (both ? side : route.tab === 'ai' ? ai : '') === 'ask' ? <AskView paper={paper} files={files} compact={both} onProof={(p, l) => void showProofs(p, l)} quote={quote} setQuote={setQuote} />
              : both && side === 'pdf' && other ? (opened.includes(other.id) && <PdfPane key={other.id} file={other} tools={false} />) : <NoteView paper={paper} files={files} compact={both} current={current} onPick={pick} focusMemo={focusMemo} />}
          </div>
        )}
      </div>
      {route.tab === 'links' && <GraphView center={paper.id} />}
    </>
  );
}

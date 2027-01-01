import { Ellipsis, FileText, FolderPen, Plus, Search, Trash2, Waypoints } from 'lucide-react';
import { useEffect, useMemo, useRef, useState } from 'react';
import { alive, db, patch, type Folder, type Mark, type Paper, type PdfFile, type Status } from '../db';
import { addPdf, makePairs, mergeInto, separate, type AddResult } from '../lib/library';
import { go } from '../route';
import { setKeepLocal, useSync } from '../sync/sync';
import { Menu, Segmented, Sheet, toast, useLive, useStored } from '../ui/kit';
import { DRAG, FolderSheet } from './Sidebar';

export const STATUS: Record<Status, string> = { todo: '읽을 예정', reading: '읽는 중', done: '읽음' };

/** 고른 파일을 넣는다. 짝 파일(pairs.json)은 함께 넣은 번역본의 논문에 쓴다. */
export async function addFiles(files: File[], options: { folderId?: string; paperId?: string }, onTwin: (t: AddResult) => void) {
  const pdfs = files.filter((f) => /\.pdf$/i.test(f.name) || f.type === 'application/pdf'), json = files.find((f) => /\.json$/i.test(f.name));
  if (!pdfs.length && !json) { toast({ text: 'PDF 파일을 넣어 주세요.' }); return; }
  let target = options.paperId;
  for (const f of pdfs) {
    try {
      const r = await addPdf(f, options);
      target = r.twin?.id ?? r.paper.id;
      if (r.duplicate) toast({ text: '이미 라이브러리에 있는 PDF입니다.', action: { name: '열기', run: () => go({ view: 'paper', id: r.paper.id, tab: 'read', both: false }) } });
      else if (r.twin) {
        // 확실한 짝은 바로 묶고 되돌릴 수 있게 알린다. 애매하면 묻는다.
        if (json || r.sure) { const undo = await mergeInto(r.paper.id, r.twin.id); toast({ text: `‘${r.twin.title}’의 원문과 번역을 묶었습니다.`, action: { name: '되돌리기', run: () => void undo() } }); } else onTwin(r);
      }
    } catch (e) { console.error(e); toast({ text: `‘${f.name}’을 열지 못했습니다. PDF 파일인지, 암호가 걸려 있는지 확인해 주세요.` }); }
  }
  if (json && target) {
    try {
      const r = await makePairs(target, JSON.parse(await json.text()));
      toast({ text: r ? `문장 짝 ${r.pairs.length}개를 읽었습니다.${r.missing ? ` ${r.missing}개는 PDF에서 찾지 못했습니다.` : ''}` : '원문과 번역 PDF가 모두 있어야 짝을 맞출 수 있습니다.' });
    } catch { toast({ text: '짝 파일을 읽지 못했습니다. pairs.json의 형식을 확인해 주세요.' }); }
  }
}

function Cover({ file }: { file?: PdfFile }) {
  const [src, set] = useState('');
  useEffect(() => { if (!file?.cover) return; const u = URL.createObjectURL(file.cover); set(u); return () => URL.revokeObjectURL(u); }, [file?.cover]);
  return src ? <img className="cov" src={src} alt="" /> : <span className="cov" />;
}

function InfoSheet({ paper, onClose }: { paper: Paper; onClose: () => void }) {
  const [v, set] = useState({ title: paper.title, authors: paper.authors, year: paper.year });
  return (
    <Sheet title="논문 정보" onClose={onClose}>
      <form onSubmit={async (e) => { e.preventDefault(); await patch('papers', paper.id, { ...v, title: v.title.trim() || paper.title }); onClose(); }}>
        <label className="t" htmlFor="pt">제목</label><input id="pt" className="in" value={v.title} onChange={(e) => set({ ...v, title: e.target.value })} />
        <label className="t" htmlFor="pa">저자</label><input id="pa" className="in" value={v.authors} onChange={(e) => set({ ...v, authors: e.target.value })} />
        <label className="t" htmlFor="py">연도</label><input id="py" className="in" inputMode="numeric" value={v.year} onChange={(e) => set({ ...v, year: e.target.value })} />
        <div className="f"><button type="button" className="btn" onClick={onClose}>취소</button><button className="btn prime">저장</button></div>
      </form>
    </Sheet>
  );
}

export function PaperMenu({ paper, files, folders, trigger }: { paper: Paper; files: PdfFile[]; folders: Folder[]; trigger: (open: () => void, isOpen: boolean) => React.ReactNode }) {
  const [sheet, setSheet] = useState(false), pick = useRef<HTMLInputElement>(null);
  const other = files.some((f) => f.lang === 'ko') ? '원문' : '번역', synced = useSync().phase !== 'off';
  const keep = (on: boolean) => { void setKeepLocal(paper.id, on); toast({ text: on ? '이 기기에만 보관합니다. 서버와 다른 기기에서는 지웁니다.' : '다른 기기와 다시 맞춥니다.', action: { name: '실행 취소', run: () => void setKeepLocal(paper.id, !on) } }); };
  const flip = (id: string) => patch('papers', paper.id, { folderIds: paper.folderIds.includes(id) ? paper.folderIds.filter((x) => x !== id) : [...paper.folderIds, id] });
  return (
    <>
      <Menu trigger={trigger}>{(close) => (
        <>
          <div className="cap2">상태</div>
          {(Object.keys(STATUS) as Status[]).map((s) => <button key={s} role="menuitemradio" aria-checked={paper.status === s} onClick={() => { void patch('papers', paper.id, { status: s }); close(); }}><span style={{ width: 15 }}>{paper.status === s ? '✓' : ''}</span>{STATUS[s]}</button>)}
          {folders.length > 0 && <><hr /><div className="cap2">폴더</div>{folders.map((f) => <button key={f.id} role="menuitemcheckbox" aria-checked={paper.folderIds.includes(f.id)} onClick={() => void flip(f.id)}><span style={{ width: 15 }}>{paper.folderIds.includes(f.id) ? '✓' : ''}</span>{f.name}</button>)}</>}
          <hr />
          {files.length < 2 ? <button onClick={() => { pick.current?.click(); close(); }}><Plus />{other} PDF 추가…</button> : <button onClick={() => { void separate(paper.id); close(); }}><FileText />번역본을 따로 두기</button>}
          <button onClick={() => { setSheet(true); close(); }}><FolderPen />정보 편집…</button>
          {synced && <button role="menuitemcheckbox" aria-checked={!!paper.keepLocal} onClick={() => { keep(!paper.keepLocal); close(); }}><span style={{ width: 15 }}>{paper.keepLocal ? '✓' : ''}</span>이 기기에만 보관</button>}
          <hr />
          <button style={{ color: 'var(--red)' }} onClick={() => { void patch('papers', paper.id, { deletedAt: Date.now() }); toast({ text: '논문을 삭제했습니다.', action: { name: '실행 취소', run: () => void patch('papers', paper.id, { deletedAt: undefined }) } }); close(); }}><Trash2 />삭제</button>
        </>
      )}</Menu>
      <input ref={pick} type="file" hidden multiple accept="application/pdf,.json" onChange={(e) => { const f = [...(e.target.files ?? [])]; e.target.value = ''; void addFiles(f, { paperId: paper.id }, () => {}); }} />
      {sheet && <InfoSheet paper={paper} onClose={() => setSheet(false)} />}
    </>
  );
}

/** 읽는 중이거나 읽을 논문은 읽기로, 다 읽은 논문은 핵심 노트로 연다. */
export const openPaper = (p: Paper) => go({ view: 'paper', id: p.id, tab: p.status === 'done' ? 'note' : 'read', both: false });

export function LibraryView({ filter, bar, onTwin }: { filter: string; bar: (title: string, trail: React.ReactNode) => React.ReactNode; onTwin: (t: AddResult) => void }) {
  const papers = useLive(async () => alive(await db.papers.toArray()), [], null as Paper[] | null);
  const files = useLive(async () => alive(await db.files.toArray()), [], [] as PdfFile[]);
  const marks = useLive(async () => alive(await db.marks.toArray()), [], [] as Mark[]);
  const folders = useLive(async () => alive(await db.folders.toArray()).sort((a, b) => a.order - b.order), [], [] as Folder[]);
  const [q, setQ] = useState(''), [sort, setSort] = useStored<'recent' | 'title'>('sort', 'recent');
  const [edit, setEdit] = useState(false), pick = useRef<HTMLInputElement>(null);
  const folder = folders.find((f) => f.id === filter);
  const title = folder?.name ?? ({ all: '전체 논문', reading: '읽는 중', todo: '읽을 예정', done: '읽음' }[filter] ?? '전체 논문');

  const shown = useMemo(() => {
    const ids = folder ? [folder.id, ...folders.filter((f) => f.parentId === folder.id).map((f) => f.id)] : null;
    const want = q.trim().toLowerCase();
    return (papers ?? []).filter((p) => (ids ? p.folderIds.some((x) => ids.includes(x)) : filter === 'reading' || filter === 'todo' || filter === 'done' ? p.status === filter : true))
      .filter((p) => !want || [p.title, p.authors, p.year, ...marks.filter((m) => m.paperId === p.id).flatMap((m) => [m.memo, m.quote])].join(' ').toLowerCase().includes(want))
      .sort((a, b) => (sort === 'title' ? a.title.localeCompare(b.title, 'ko') : (b.openedAt ?? b.createdAt) - (a.openedAt ?? a.createdAt)));
  }, [papers, folder, folders, filter, q, marks, sort]);

  const add = (list: FileList | null) => { if (list?.length) void addFiles([...list], { folderId: folder?.id }, onTwin); };
  const addButton = <button type="button" className="btn prime" onClick={() => pick.current?.click()}><Plus />PDF 추가</button>;
  return (
    <>
      {bar('', <>
        {folder && <Menu trigger={(open, on) => <span className="cap glass"><button type="button" className="ib" aria-label="폴더 메뉴" title="폴더 메뉴" aria-expanded={on} onClick={open}><Ellipsis /></button></span>}>{(close) => <>
          <button onClick={() => { go({ view: 'graph', folder: folder.id }); close(); }}><Waypoints />그래프로 보기</button>
          <button onClick={() => { setEdit(true); close(); }}><FolderPen />폴더 편집…</button><hr />
          <button style={{ color: 'var(--red)' }} onClick={() => { void patch('folders', folder.id, { deletedAt: Date.now() }); go({ view: 'library', filter: 'all' }); toast({ text: '폴더를 삭제했습니다. 논문은 그대로 있습니다.', action: { name: '실행 취소', run: () => void patch('folders', folder.id, { deletedAt: undefined }) } }); close(); }}><Trash2 />폴더 삭제</button>
        </>}</Menu>}
        {addButton}
      </>)}
      <input ref={pick} type="file" hidden multiple accept="application/pdf,.json" onChange={(e) => { add(e.target.files); e.target.value = ''; }} />
      <div className="page">
        <div className="head"><h2>{title}</h2>
          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
            <Segmented label="정렬" value={sort} options={[{ id: 'recent', name: '최근' }, { id: 'title', name: '제목' }]} onChange={setSort} />
            <label className="search"><Search /><input type="search" id="search" value={q} placeholder="제목, 메모 검색" aria-label={`${title}에서 검색`} onChange={(e) => setQ(e.target.value)} /></label>
          </div>
        </div>
        {papers === null ? null : shown.length ? (
          <ul className="list">
            {shown.map((p) => {
              const own = files.filter((f) => f.paperId === p.id), n = marks.filter((m) => m.paperId === p.id).length;
              return (
                <li key={p.id} className="li" draggable onDragStart={(e) => { e.dataTransfer.setData(DRAG, p.id); e.dataTransfer.effectAllowed = 'link'; }}
                  onDragOver={(e) => { if (own.length < 2 && e.dataTransfer.types.includes('Files')) { e.preventDefault(); e.stopPropagation(); } }}
                  onDrop={(e) => { if (own.length < 2 && e.dataTransfer.files.length) { e.preventDefault(); e.stopPropagation(); void addFiles([...e.dataTransfer.files], { paperId: p.id }, onTwin); } }}>
                  <Cover file={own.find((f) => f.lang === 'en') ?? own[0]} />
                  <div><button type="button" className="tt" onClick={() => openPaper(p)}>{p.title}</button>
                    <p className="mt">{[p.authors, p.year, STATUS[p.status], own.length > 1 ? '원문과 번역' : own[0]?.lang === 'ko' ? '번역' : '', n ? `표시 ${n}개` : '', p.keepLocal ? '이 기기에만 보관' : ''].filter(Boolean).join(', ')}</p></div>
                  <div className="ac"><PaperMenu paper={p} files={own} folders={folders} trigger={(open, on) => <button type="button" className="ib" aria-label={`${p.title} 메뉴`} aria-expanded={on} onClick={open}><Ellipsis /></button>} /></div>
                </li>
              );
            })}
          </ul>
        ) : (
          <div className="empty"><div><FileText /><h3>{q ? '찾은 논문이 없습니다' : '아직 논문이 없습니다'}</h3><p>{q ? '다른 낱말로 찾아보세요.' : 'PDF를 이 창에 끌어다 놓거나 추가 단추를 누르세요. 번역본은 원문과 한 편으로 묶을 수 있습니다.'}</p></div></div>
        )}
      </div>
      {edit && folder && <FolderSheet folder={folder} onClose={() => setEdit(false)} />}
    </>
  );
}

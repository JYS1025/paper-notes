import { BookOpen, ChevronRight, CircleCheck, Clock, Folder as FolderIcon, FolderPlus, Library, PanelLeft, Waypoints } from 'lucide-react';
import { useState } from 'react';
import { alive, db, patch, uid, type Folder } from '../db';
import { go, useRoute } from '../route';
import { IconButton, Sheet, useLive, useStored } from '../ui/kit';

export const DRAG = 'application/x-paper';

export async function putInFolder(paperId: string, folderId: string) {
  const p = await db.papers.get(paperId);
  if (p && !p.folderIds.includes(folderId)) await patch('papers', paperId, { folderIds: [...p.folderIds, folderId] });
}

export function FolderSheet({ folder, onClose }: { folder: Partial<Folder>; onClose: () => void }) {
  const [name, setName] = useState(folder.name ?? '');
  const folders = useLive(async () => alive(await db.folders.orderBy('id').toArray()), [], [] as Folder[]);
  const [parent, setParent] = useState(folder.parentId ?? '');
  const hasChildren = folders.some((f) => f.parentId === folder.id);
  const save = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!name.trim()) return;
    if (folder.id) await patch('folders', folder.id, { name: name.trim(), parentId: parent || null });
    else await db.folders.put({ id: uid(), name: name.trim(), parentId: parent || null, order: Date.now(), updatedAt: Date.now() });
    onClose();
  };
  return (
    <Sheet title={folder.id ? '폴더 편집' : '새 폴더'} onClose={onClose}>
      <form onSubmit={save}>
        <label className="t" htmlFor="fname">이름</label><input id="fname" className="in" autoFocus value={name} onChange={(e) => setName(e.target.value)} />
        <label className="t" htmlFor="fparent">상위 폴더</label>
        <select id="fparent" className="in" value={parent} disabled={hasChildren} onChange={(e) => setParent(e.target.value)}>
          <option value="">없음</option>{folders.filter((f) => !f.parentId && f.id !== folder.id).map((f) => <option key={f.id} value={f.id}>{f.name}</option>)}
        </select>
        <div className="f"><button type="button" className="btn" onClick={onClose}>취소</button><button className="btn prime" disabled={!name.trim()}>저장</button></div>
      </form>
    </Sheet>
  );
}

export function Sidebar({ onToggle, onNavigate, foot }: { onToggle: () => void; onNavigate: () => void; foot: React.ReactNode }) {
  const route = useRoute();
  const folders = useLive(async () => alive(await db.folders.toArray()).sort((a, b) => a.order - b.order), [], [] as Folder[]);
  const papers = useLive(async () => alive(await db.papers.toArray()), [], []);
  const [closed, setClosed] = useStored<string[]>('closed-folders', []);
  const [sheet, setSheet] = useState(false), [over, setOver] = useState('');
  const here = route.view === 'library' ? route.filter : '';
  const kids = (id: string) => folders.filter((f) => f.parentId === id);
  const count = (id: string) => { const ids = [id, ...kids(id).map((f) => f.id)]; return papers.filter((p) => p.folderIds.some((x) => ids.includes(x))).length; };
  const open = (filter: string) => { go({ view: 'library', filter }); onNavigate(); };
  const item = (id: string, name: string, icon: React.ReactNode, n: number, folder = false) => (
    <button type="button" className={`sr1${over === id ? ' drop' : ''}`} aria-current={here === id} onClick={() => open(id)}
      onDragOver={folder ? (e) => { if (e.dataTransfer.types.includes(DRAG)) { e.preventDefault(); setOver(id); } } : undefined}
      onDragLeave={folder ? () => setOver('') : undefined}
      onDrop={folder ? (e) => { const p = e.dataTransfer.getData(DRAG); setOver(''); if (p) { e.preventDefault(); e.stopPropagation(); void putInFolder(p, id); } } : undefined}>
      {icon}<span className="nm">{name}</span><span className="ct">{n}</span>
    </button>
  );
  const row = (f: Folder, depth = 0): React.ReactNode => {
    const sub = kids(f.id), isOpen = !closed.includes(f.id);
    return (
      <div key={f.id}>
        <div className="tw" style={{ paddingLeft: depth * 16 }}>
          {sub.length ? <button type="button" className="dis" aria-expanded={isOpen} aria-label={`${f.name} ${isOpen ? '접기' : '펼치기'}`} onClick={() => setClosed(isOpen ? [...closed, f.id] : closed.filter((x) => x !== f.id))}><ChevronRight /></button> : <span className="dis" />}
          {item(f.id, f.name, <FolderIcon />, count(f.id), true)}
        </div>
        {isOpen && sub.map((c) => row(c, depth + 1))}
      </div>
    );
  };
  return (
    <nav className="side glass" aria-label="사이드바">
      <div className="top"><IconButton label="사이드바 가리기" keys="⌃⌘S" onClick={onToggle}><PanelLeft /></IconButton></div>
      <div className="scroll">
        <h2>라이브러리</h2>
        {item('all', '전체 논문', <Library />, papers.length)}
        {item('reading', '읽는 중', <BookOpen />, papers.filter((p) => p.status === 'reading').length)}
        {item('todo', '읽을 예정', <Clock />, papers.filter((p) => p.status === 'todo').length)}
        {item('done', '읽음', <CircleCheck />, papers.filter((p) => p.status === 'done').length)}
        <button type="button" className="sr1" aria-current={route.view === 'graph'} onClick={() => { go({ view: 'graph' }); onNavigate(); }}><Waypoints /><span className="nm">전체 그래프</span></button>
        <h2>폴더<IconButton label="새 폴더" onClick={() => setSheet(true)}><FolderPlus /></IconButton></h2>
        {folders.filter((f) => !f.parentId || !folders.some((x) => x.id === f.parentId)).map((f) => row(f))}
        {!folders.length && <p className="ter" style={{ padding: '4px 10px' }}>폴더를 만들고 논문을 끌어다 놓으세요.</p>}
      </div>
      {foot}
      {sheet && <FolderSheet folder={{}} onClose={() => setSheet(false)} />}
    </nav>
  );
}

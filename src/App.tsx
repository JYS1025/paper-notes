import { Ellipsis, HardDrive, PanelLeft, Settings } from 'lucide-react';
import { useCallback, useEffect, useState } from 'react';
import { alive, db } from './db';
import { mergeInto, type AddResult } from './lib/library';
import { useRoute } from './route';
import { useSync } from './sync/sync';
import { IconButton, Menu, mod, Sheet, toast, Toasts, useLive, useStored } from './ui/kit';
import { GraphView } from './views/Graph';
import { addFiles, LibraryView } from './views/Library';
import { PaperView } from './views/PaperView';
import { Sidebar } from './views/Sidebar';
import { SyncChip, SyncRow, SyncSection } from './views/SyncParts';

const narrow = () => innerWidth <= 760;
/** 논문을 읽을 때는 PDF에 폭이 더 필요해서 iPad 세로에서도 사이드바를 위에 띄운다 */
const floating = () => innerWidth <= 900;

function SettingsSheet({ onClose }: { onClose: () => void }) {
  const { phase } = useSync(), [kept, setKept] = useState<boolean | null>(null), [used, setUsed] = useState('');
  const counts = useLive(async () => ({ papers: alive(await db.papers.toArray()).length, marks: alive(await db.marks.toArray()).length }), [], { papers: 0, marks: 0 });
  useEffect(() => { void navigator.storage?.persisted?.().then(setKept); void navigator.storage?.estimate?.().then((e) => setUsed(`${((e.usage ?? 0) / 1048576).toFixed(1)}MB`)); }, []);
  return (
    <Sheet title="설정" onClose={onClose}>
      <div className="opt"><div><strong>이 기기에 저장된 자료</strong><p>논문 {counts.papers}편, 표시 {counts.marks}개{used && `, ${used} 사용`}</p></div></div>
      <div className="opt"><div><strong>자료 보존</strong><p>{kept ? '브라우저가 자료를 스스로 지우지 않습니다.' : '저장 공간이 부족하면 브라우저가 자료를 지울 수 있습니다.'}</p></div>
        {!kept && <button className="btn" onClick={async () => { const ok = await navigator.storage?.persist?.(); setKept(!!ok); if (!ok) toast({ text: '브라우저가 허용하지 않았습니다. 앱을 홈 화면이나 Dock에 추가한 뒤 다시 해 보세요.' }); }}><HardDrive />보존 요청</button>}</div>
      <SyncSection />
      <div className="f"><button className={`btn${phase === 'on' ? ' prime' : ''}`} onClick={onClose}>완료</button></div>
    </Sheet>
  );
}

export function App() {
  const route = useRoute();
  const [sideLib, setSideLib] = useStored('side-library', !narrow()), [sidePaper, setSidePaper] = useStored('side-paper', false), [slot, setSlot] = useState<HTMLElement | null>(null);
  const inPaper = route.view === 'paper', side = inPaper ? sidePaper : sideLib;
  const toggle = useCallback(() => (inPaper ? setSidePaper(!side) : setSideLib(!side)), [inPaper, side, setSideLib, setSidePaper]);
  const [settings, setSettings] = useState(false), [twin, setTwin] = useState<AddResult | null>(null), [dropping, setDropping] = useState(false);
  const paper = useLive(async () => (route.view === 'paper' ? await db.papers.get(route.id) : undefined), [route.view === 'paper' ? route.id : ''], undefined);

  useEffect(() => { document.title = route.view === 'graph' ? '전체 그래프' : route.view === 'paper' ? (paper?.title ?? '논문') : '라이브러리'; }, [route, paper?.title]);
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if ((e.metaKey || e.ctrlKey) && e.key === ',') { e.preventDefault(); setSettings(true); }
      if (e.metaKey && e.ctrlKey && e.key.toLowerCase() === 's') { e.preventDefault(); toggle(); }
      if ((e.metaKey || e.ctrlKey) && !e.shiftKey && e.key.toLowerCase() === 'f') { const s = document.getElementById('search'); if (s) { e.preventDefault(); s.focus(); } }
    };
    addEventListener('keydown', key);
    return () => removeEventListener('keydown', key);
  }, [toggle]);

  /** HIG Toolbars: 앞에는 이동과 제목, 가운데에는 보기 전환, 뒤에는 동작. 묶음은 세 개까지. */
  const bar = (title: string, trail: React.ReactNode, mid?: React.ReactNode, lead?: React.ReactNode) => (
    <header className="bar">
      <div className="lead">{!side && <span className="cap glass"><IconButton label="사이드바 보기" keys="⌃⌘S" onClick={toggle}><PanelLeft /></IconButton></span>}{lead}{title && <h1 title={title}>{title}</h1>}</div>
      <div className="mid">{mid}</div>
      <div className="trail">{trail}{!inPaper && <Menu trigger={(o, on) => <span className="cap glass"><IconButton label="더 보기" aria-expanded={on} onClick={o}><Ellipsis /></IconButton></span>}>{(close) => <button onClick={() => { setSettings(true); close(); }}><Settings />설정…<span className="kbd">{mod},</span></button>}</Menu>}</div>
    </header>
  );
  const hasFiles = (e: React.DragEvent) => e.dataTransfer.types.includes('Files');
  return (
    <div className="app" data-in={inPaper ? 'paper' : undefined} data-side={side ? 'open' : 'closed'}
      onDragEnter={(e) => { if (hasFiles(e)) setDropping(true); }} onDragOver={(e) => { if (hasFiles(e)) e.preventDefault(); }}
      onDragLeave={(e) => { if (!e.relatedTarget) setDropping(false); }} onDropCapture={() => setDropping(false)}
      onDrop={(e) => { if (!hasFiles(e)) return; e.preventDefault(); const f = [...e.dataTransfer.files]; void addFiles(f, inPaper ? { paperId: route.id } : { folderId: route.view === 'library' && !['all', 'reading', 'todo'].includes(route.filter) ? route.filter : undefined }, setTwin); }}>
      {inPaper ? <nav className="side glass" aria-label="논문 탐색"><div className="top"><IconButton label="사이드바 가리기" keys="⌃⌘S" onClick={toggle}><PanelLeft /></IconButton></div><div className="slot" ref={setSlot} /><SyncRow onOpen={() => setSettings(true)} /></nav> : <Sidebar foot={<SyncRow onOpen={() => setSettings(true)} />} onToggle={toggle} onNavigate={() => { if (narrow()) { setSideLib(false); setSidePaper(false); } }} />}
      <div className="scrim" onClick={toggle} />
      <main className="main">
        {route.view === 'library' && <LibraryView key={route.filter} filter={route.filter} bar={bar} onTwin={setTwin} />}
        {route.view === 'graph' && <>{bar('전체 그래프', null)}<GraphView folder={route.folder} /></>}
        {route.view === 'paper' && <PaperView route={route} bar={bar} slot={slot} onNavigate={() => { if (floating()) setSidePaper(false); }} />}
      </main>
      {dropping && <div className="dropz">{inPaper ? '놓으면 이 논문의 번역본이나 짝 파일로 추가합니다' : '놓으면 라이브러리에 추가합니다'}</div>}
      {settings && <SettingsSheet onClose={() => setSettings(false)} />}
      {twin?.twin && <Sheet title="같은 논문으로 보입니다" onClose={() => setTwin(null)}>
        <p className="sec">‘{twin.file.name}’이 라이브러리에 있는 ‘{twin.twin.title}’의 {twin.file.lang === 'ko' ? '번역본' : '원문'}으로 보입니다. 묶으면 한 편으로 보이고 표시와 메모가 한 노트에 모입니다.</p>
        <div className="f"><button className="btn" onClick={() => setTwin(null)}>따로 두기</button><button className="btn prime" onClick={async () => { const t = twin; setTwin(null); await mergeInto(t.paper.id, t.twin!.id); toast({ text: '한 논문으로 묶었습니다.' }); }}>한 논문으로 묶기</button></div>
      </Sheet>}
      {!side && <SyncChip onOpen={() => setSettings(true)} />}
      <Toasts />
    </div>
  );
}

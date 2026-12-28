import { Plus } from 'lucide-react';
import { useEffect, useMemo, useRef, useState } from 'react';
import { alive, db, patch, uid, type Folder, type Link, type Mark, type Paper, type Relation } from '../db';
import { go } from '../route';
import { Sheet, toast, useLive } from '../ui/kit';
import { openPaper } from './Library';

export const RELATIONS: { id: Relation; name: string; color: string; dash?: string }[] = [
  { id: 'support', name: '근거가 됨', color: 'light-dark(#0064d2,#5eb0ff)' }, { id: 'extend', name: '확장함', color: 'light-dark(#1f7a34,#5fd47a)' },
  { id: 'contrast', name: '다르게 봄', color: 'light-dark(#c2185b,#ff86b0)', dash: '9 4' }, { id: 'same', name: '같은 문제', color: 'light-dark(#7a4fc0,#bfa2ff)', dash: '2 5' }, { id: 'cite', name: '인용함', color: 'light-dark(#6c6c70,#aeaeb2)', dash: '5 5' },
];
export const relation = (id: Relation) => RELATIONS.find((r) => r.id === id)!;
type Point = { x: number; y: number };

export function LinkSheet({ from, papers, onClose }: { from: Paper; papers: Paper[]; onClose: () => void }) {
  const others = papers.filter((p) => p.id !== from.id), [v, set] = useState({ to: others[0]?.id ?? '', relation: 'extend' as Relation, reason: '' });
  return (
    <Sheet title="연결 추가" onClose={onClose}>
      {others.length ? (
        <form onSubmit={async (e) => { e.preventDefault(); await db.links.put({ id: uid(), from: from.id, ...v, reason: v.reason.trim(), by: 'me', updatedAt: Date.now() }); onClose(); }}>
          <label className="t" htmlFor="lr">관계</label><select id="lr" className="in" value={v.relation} onChange={(e) => set({ ...v, relation: e.target.value as Relation })}>{RELATIONS.map((r) => <option key={r.id} value={r.id}>{r.name}</option>)}</select>
          <label className="t" htmlFor="lt">논문</label><select id="lt" className="in" value={v.to} onChange={(e) => set({ ...v, to: e.target.value })}>{others.map((p) => <option key={p.id} value={p.id}>{p.title}</option>)}</select>
          <label className="t" htmlFor="lw">이유</label><textarea id="lw" className="field" value={v.reason} onChange={(e) => set({ ...v, reason: e.target.value })} />
          <div className="f"><button type="button" className="btn" onClick={onClose}>취소</button><button className="btn prime">추가</button></div>
        </form>
      ) : <><p className="sec">연결할 다른 논문이 없습니다. 라이브러리에 논문을 더 넣어 주세요.</p><div className="f"><button className="btn" onClick={onClose}>닫기</button></div></>}
    </Sheet>
  );
}

/** 전체 그래프는 폴더별로 모아 그리고, 논문 하나의 그래프는 그 논문을 가운데에 둔다. */
export function GraphView({ center, folder }: { center?: string; folder?: string }) {
  const papers = useLive(async () => alive(await db.papers.toArray()).sort((a, b) => a.createdAt - b.createdAt), [], [] as Paper[]);
  const folders = useLive(async () => alive(await db.folders.toArray()).sort((a, b) => a.order - b.order), [], [] as Folder[]);
  const links = useLive(async () => alive(await db.links.toArray()), [], [] as Link[]);
  const marks = useLive(async () => alive(await db.marks.toArray()), [], [] as Mark[]);
  const host = useRef<HTMLDivElement>(null), [size, setSize] = useState({ w: 800, h: 560 }), [pick, setPick] = useState(''), [sheet, setSheet] = useState(false);
  useEffect(() => { const ro = new ResizeObserver(([e]) => setSize({ w: e.contentRect.width, h: e.contentRect.height })); if (host.current) ro.observe(host.current); return () => ro.disconnect(); }, []);

  const { points, boxes, height } = useMemo(() => {
    const points = new Map<string, Point>(), boxes: { name: string; x: number; y: number; w: number; h: number; id: string }[] = [];
    if (center) {
      const near = [...new Set(links.flatMap((l) => (l.from === center ? [l.to] : l.to === center ? [l.from] : [])))].filter((id) => papers.some((p) => p.id === id));
      points.set(center, { x: size.w / 2, y: size.h / 2 });
      near.forEach((id, i) => { const t = -Math.PI / 2 + (i * 2 * Math.PI) / near.length; points.set(id, { x: size.w / 2 + Math.cos(t) * Math.min(size.w * 0.36, 320), y: size.h / 2 + Math.sin(t) * size.h * 0.34 }); });
      return { points, boxes, height: size.h };
    }
    const show = folder ? [folder, ...folders.filter((f) => f.parentId === folder).map((f) => f.id)] : null;
    const groups = [...folders.map((f) => ({ id: f.id, name: f.name, list: papers.filter((p) => p.folderIds[0] === f.id) })), { id: '', name: '폴더 없음', list: papers.filter((p) => !folders.some((f) => f.id === p.folderIds[0])) }].filter((g) => g.list.length && (!show || show.includes(g.id)));
    const cols = Math.max(1, Math.min(groups.length, Math.floor(size.w / 250))), cw = (size.w - 16 * (cols + 1)) / cols, per = Math.max(1, Math.floor(cw / 118)), top = Array(cols).fill(16) as number[];
    for (const g of groups) {
      const c = top.indexOf(Math.min(...top)), h = 44 + Math.ceil(g.list.length / per) * 88, x = 16 + c * (cw + 16), y = top[c];
      boxes.push({ id: g.id, name: g.name, x, y, w: cw, h });
      g.list.forEach((p, i) => { const row = Math.floor(i / per), n = Math.min(per, g.list.length - row * per); points.set(p.id, { x: x + (cw * ((i % per) + 0.5)) / n, y: y + 62 + row * 88 }); });
      top[c] += h + 16;
    }
    return { points, boxes, height: Math.max(size.h, ...top) };
  }, [papers, folders, links, size, center, folder]);

  const focus = pick && points.has(pick) ? pick : center ?? '', shown = links.filter((l) => points.has(l.from) && points.has(l.to) && (!center || l.from === center || l.to === center));
  const near = new Set([focus, ...shown.flatMap((l) => (l.from === focus ? [l.to] : l.to === focus ? [l.from] : []))]);
  const paper = papers.find((p) => p.id === focus), cards = links.filter((l) => l.from === focus || l.to === focus);
  const short = (t: string) => { const s = t.split(':')[0]; return s.length > 18 ? `${s.slice(0, 17)}…` : s; };
  const press = (id: string) => { if (center && id !== center) go({ view: 'paper', id, tab: 'links', both: false }); else setPick(id === pick ? '' : id); };
  return (
    <div className="gw">
      <div ref={host} style={{ overflowY: height > size.h + 1 ? 'auto' : 'hidden', minHeight: 0 }}>
        <svg className="g" style={{ height }} role="group" aria-label={center ? '이 논문과 이어진 논문' : '읽은 논문 전체의 연결'}>
          {boxes.map((b) => <g key={b.id}><rect className="fd" x={b.x} y={b.y} width={b.w} height={b.h} rx={16} /><text className="fn" x={b.x + 14} y={b.y + 23}>{b.name}</text></g>)}
          {shown.map((l) => { const a = points.get(l.from)!, b = points.get(l.to)!, r = relation(l.relation), hot = !focus || l.from === focus || l.to === focus; return <g key={l.id} opacity={hot ? 1 : 0.18}><line x1={a.x} y1={a.y} x2={b.x} y2={b.y} style={{ stroke: r.color }} strokeWidth={2.2} strokeDasharray={r.dash} />{center && <text x={(a.x + b.x) / 2} y={(a.y + b.y) / 2 + 4} style={{ fill: r.color, fontWeight: 600 }}>{r.name}</text>}</g>; })}
          {papers.filter((p) => points.has(p.id)).map((p) => { const at = points.get(p.id)!, n = marks.filter((m) => m.paperId === p.id).length, size = p.id === center ? 18 : Math.min(17, 8 + Math.sqrt(n) * 1.8);
            return <g key={p.id} className="nd" role="button" tabIndex={0} aria-label={p.title} aria-pressed={p.id === focus} opacity={!focus || near.has(p.id) ? 1 : 0.35} onClick={() => press(p.id)} onKeyDown={(e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); press(p.id); } }}>
              <circle cx={at.x} cy={at.y} r={22} fill="transparent" /><circle cx={at.x} cy={at.y} r={size} style={{ fill: p.id === focus ? 'var(--blue)' : p.status === 'todo' ? 'var(--bg)' : 'var(--label)', stroke: p.id === focus ? 'var(--blue)' : 'var(--label)' }} strokeWidth={1.8} strokeDasharray={p.status === 'todo' ? '3 3' : undefined} />
              <text x={at.x} y={at.y + size + 16}>{short(p.title)}</text></g>; })}
        </svg>
      </div>
      <aside>
        {paper ? <>
          <h3 style={{ font: 'var(--title3)' }}>{paper.title}</h3>
          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', margin: '10px 0 14px' }}>
            {!center && <><button className="btn prime" onClick={() => openPaper(paper)}>열기</button><button className="btn" onClick={() => go({ view: 'paper', id: paper.id, tab: 'links', both: false })}>주변만 보기</button></>}
            <button className="btn" onClick={() => setSheet(true)}><Plus />연결 추가</button>
          </div>
          {cards.map((l) => { const o = papers.find((p) => p.id === (l.from === focus ? l.to : l.from)), r = relation(l.relation); return o && <div className="card" key={l.id}>
            <button className="link" onClick={() => (center ? go({ view: 'paper', id: o.id, tab: 'links', both: false }) : setPick(o.id))}>{o.title}</button><p style={{ color: r.color, fontWeight: 600 }}>{r.name}</p>{l.reason && <p>{l.reason}</p>}
            <button className="sec" style={{ marginTop: 6, textDecoration: 'underline' }} onClick={() => { void patch('links', l.id, { deletedAt: Date.now() }); toast({ text: '연결을 끊었습니다.', action: { name: '실행 취소', run: () => void patch('links', l.id, { deletedAt: undefined }) } }); }}>연결 끊기</button></div>; })}
          {!cards.length && <p className="sec">아직 이어진 논문이 없습니다.</p>}
        </> : <><h3 style={{ font: 'var(--title3)' }}>{folder ? folders.find((f) => f.id === folder)?.name : '읽은 논문 전체'}</h3><p className="sec" style={{ marginTop: 4 }}>논문 {points.size}편, 연결 {shown.length}개</p>
          <p className="sec" style={{ marginTop: 12 }}>{papers.length ? '논문을 누르면 이어진 이유를 볼 수 있습니다. 점선 원은 아직 읽지 않은 논문입니다.' : '라이브러리에 논문을 넣으면 이곳에 나타납니다.'}</p></>}
      </aside>
      {sheet && paper && <LinkSheet from={paper} papers={papers} onClose={() => setSheet(false)} />}
    </div>
  );
}

import { useEffect, useMemo, useRef, useState } from 'react';
import { alive, db, type Lang, type Mark, type Paper, type PaperPairs, type Past, type PdfFile } from '../db';
import { KINDS, kindOf } from '../lib/kinds';
import { rows, type Row } from '../lib/note';
import type { Sentence } from '../lib/sentences';
import { removeMark, setMemo } from '../pdf/edit';
import { Segmented, Sheet, toast, useLive, useStored } from '../ui/kit';

const SHAPE: Record<string, string> = { underline: '밑줄', strikeout: '취소선', squiggly: '물결 밑줄', text: '메모', ink: '필기', 'free-text': '텍스트 상자', square: '사각형', circle: '타원', line: '선' };
export const kindName = (m: Mark) => (m.kind ? kindOf(m.kind).name : m.subtype === 'highlight' ? '형광펜' : (SHAPE[m.subtype] ?? '표시'));

export function useNote(paperId: string) {
  return useLive(async () => {
    const [marks, texts, pairs] = await Promise.all([db.marks.where('paperId').equals(paperId).toArray(), db.texts.where('paperId').equals(paperId).toArray(), db.pairs.get(paperId)]);
    const files = alive(await db.files.where('paperId').equals(paperId).toArray());
    const by: Partial<Record<Lang, Sentence[]>> = {};
    for (const t of texts) { const f = files.find((x) => x.id === t.id); if (f) by[f.lang] = t.sentences; }
    return { rows: rows(alive(marks), by, pairs?.pairs ?? []), pairs };
  }, [paperId], null as null | { rows: Row[]; pairs?: PaperPairs });
}

function Memo({ mark, autoFocus }: { mark: Mark; autoFocus: boolean }) {
  const [open, setOpen] = useState(autoFocus), [text, setText] = useState(mark.memo), box = useRef<HTMLTextAreaElement>(null);
  useEffect(() => { if (!open) setText(mark.memo); }, [mark.memo, open]);
  useEffect(() => { if (autoFocus) setOpen(true); }, [autoFocus]);
  useEffect(() => { if (open) box.current?.focus({ preventScroll: true }); }, [open]);
  const save = () => { setOpen(false); if (text.trim() !== mark.memo) void setMemo(mark, text.trim()).catch((e) => { console.error(e); toast({ text: '메모를 저장하지 못했습니다. 논문을 다시 연 뒤 시도해 주세요.' }); }); };
  if (!open) return <button type="button" className={`tx${mark.memo ? '' : ' no'}`} onClick={() => setOpen(true)}>{mark.memo || '메모 쓰기'}</button>;
  return <textarea ref={box} className="field" value={text} aria-label="메모" placeholder="이 대목에 대한 메모" onChange={(e) => setText(e.target.value)} onBlur={save}
    onKeyDown={(e) => { if (e.key === 'Enter' && !e.shiftKey && !e.nativeEvent.isComposing) { e.preventDefault(); e.currentTarget.blur(); } if (e.key === 'Escape') { setText(mark.memo); setOpen(false); } }} />;
}

export function NoteView({ paper, files, compact, current, onPick, focusMemo }: { paper: Paper; files: PdfFile[]; compact: boolean; current: string; onPick: (m: Mark) => void; focusMemo: string }) {
  const note = useNote(paper.id), [by, setBy] = useStored<'paper' | 'kind'>('note-by', 'paper'), [ko, setKo] = useStored('note-ko', false);
  const host = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!current) return;
    const el = host.current?.querySelector<HTMLElement>(`[data-mark="${CSS.escape(current)}"]`);
    if (el && host.current) host.current.scrollTop = el.offsetTop - 70;
  }, [current, note === null]);

  const groups = useMemo(() => {
    const list = note?.rows ?? [];
    if (by === 'kind') return [...KINDS.map((k) => ({ title: k.name, sub: '', list: list.filter((r) => r.mark.kind === k.id) })), { title: '그 밖의 표시', sub: '', list: list.filter((r) => !r.mark.kind) }].filter((g) => g.list.length);
    const out: { title: string; sub: string; list: Row[] }[] = [];
    for (const r of list) {
      const last = out[out.length - 1];
      if (last && last.title === (r.section || '본문')) last.list.push(r); else out.push({ title: r.section || '본문', sub: r.page === null ? '' : `${r.page + 1}쪽`, list: [r] });
    }
    return out;
  }, [note, by]);

  const past = useLive(() => db.past.where('paperId').equals(paper.id).toArray(), [paper.id], [] as Past[]);
  const memos = note?.rows.filter((r) => r.mark.memo).length ?? 0;
  return (
    <div className="nt" ref={host}>
      <div className="doc">
        {!compact && <><h2>{paper.title}</h2><p className="sec" style={{ marginTop: 4 }}>{[paper.authors, paper.year, `표시 ${note?.rows.length ?? 0}개`, `메모 ${memos}개`].filter(Boolean).join(', ')}</p></>}
        <div className="hd" style={compact ? { marginTop: 0 } : undefined}>
          {!compact && <h3>내 표시와 메모</h3>}
          <div style={{ display: 'flex', gap: 14, alignItems: 'center', flexWrap: 'wrap' }}>
            {files.length > 1 && <label className="chk"><input type="checkbox" checked={ko} onChange={(e) => setKo(e.target.checked)} />번역도 함께 보기</label>}
            <Segmented label="묶는 기준" value={by} options={[{ id: 'paper', name: '논문 순서' }, { id: 'kind', name: '종류별' }]} onChange={setBy} />
          </div>
        </div>
        {note && !note.rows.length && <div className="empty"><div><h3>아직 표시한 곳이 없습니다</h3><p>읽기에서 문장을 고르고 색을 누르면, 앞뒤 문장과 함께 이곳에 정리됩니다.</p></div></div>}
        {groups.map((g) => (
          <section key={g.title + g.list[0].mark.id} aria-label={g.title}>
            <h4>{g.title}{g.sub && <span>{g.sub}</span>}</h4>
            {g.list.map((r) => <NoteRow key={r.mark.id} r={r} past={past.filter((x) => x.markId === r.mark.id)} on={current === r.mark.id} ko={ko} both={files.length > 1} byKind={by === 'kind'} onPick={onPick} focus={focusMemo === r.mark.id} />)}
          </section>
        ))}
      </div>
    </div>
  );
}

/** 두 기기에서 같은 메모를 고쳤을 때 밀려난 쪽. 되돌리면 지금 메모와 자리를 바꾼다. */
function PastMemos({ mark, past }: { mark: Mark; past: Past[] }) {
  const [open, setOpen] = useState(false);
  const back = async (p: Past) => {
    try { await setMemo(mark, p.memo); await db.past.put({ ...p, memo: mark.memo, updatedAt: Date.now() }); setOpen(false); } catch (e) { console.error(e); toast({ text: '메모를 되돌리지 못했습니다. 논문을 다시 연 뒤 시도해 주세요.' }); }
  };
  return <>
    <button type="button" className="link" onClick={() => setOpen(true)}>다른 기기에서 쓴 메모 {past.length}개</button>
    {open && <Sheet title="다른 기기에서 쓴 메모" onClose={() => setOpen(false)}>
      <p className="sec">같은 메모를 두 기기에서 고쳐 나중에 쓴 내용이 남았습니다. 밀려난 내용은 30일 동안 보관합니다.</p>
      {past.map((p) => <div className="opt" key={p.id}><p className="keep">{p.memo}</p><button className="btn" onClick={() => void back(p)}>이 메모로 되돌리기</button></div>)}
      <div className="f"><button className="btn prime" onClick={() => setOpen(false)}>완료</button></div>
    </Sheet>}
  </>;
}

function NoteRow({ r, past, on, ko, both, byKind, onPick, focus }: { r: Row; past: Past[]; on: boolean; ko: boolean; both: boolean; byKind: boolean; onPick: (m: Mark) => void; focus: boolean }) {
  const m = r.mark, cls = m.subtype === 'highlight' ? `k-${m.kind ?? 'none'}` : '';
  const info = [byKind ? '' : kindName(m), byKind && r.page !== null ? `${r.page + 1}쪽` : '', both && m.lang === 'ko' ? '번역본에서 표시' : '', r.missing ? '원문 문장을 찾지 못함' : '', r.unsure ? '짝 확인 필요' : ''].filter(Boolean).join(', ');
  return (
    <div className={`rw${on ? ' on' : ''}`} data-mark={m.id}>
      <button type="button" className="ps" lang={r.missing ? 'ko' : 'en'} onClick={() => onPick(m)} title="읽기에서 이 대목 보기">
        {r.before && <span className="cx">{r.before} </span>}
        {r.parts.length ? r.parts.map((p, i) => (p.on ? <mark key={i} className={cls} style={cls ? undefined : { background: 'none', textDecoration: m.subtype === 'strikeout' ? 'line-through' : m.subtype === 'underline' || m.subtype === 'squiggly' ? 'underline' : undefined }}>{p.text}</mark> : <span key={i}>{p.text}</span>)) : <span className="cx">글자가 없는 자리의 표시</span>}
        {r.after && <span className="cx"> {r.after}</span>}
        <small>{info}</small>
        {(ko || r.unsure) && r.other && !r.missing && <span className="oth" lang="ko">{r.other}</span>}
      </button>
      <div className="mm">
        <Memo mark={m} autoFocus={focus} />
        {past.length > 0 && <PastMemos mark={m} past={past} />}
        {on && <div className="r"><button type="button" style={{ textDecoration: 'underline' }} onClick={() => void removeMark(m).catch(() => toast({ text: '표시를 지우지 못했습니다.' }))}>표시 지우기</button></div>}
      </div>
    </div>
  );
}

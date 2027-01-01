import { ArrowUp, ChartSpline, ChevronDown, Ellipsis, Pencil, Square, X } from 'lucide-react';
import { useEffect, useMemo, useRef, useState } from 'react';
import { alive, db, type Lang, type Paper, type PdfFile } from '../db';
import { blocks, LINE_KINDS, locate, readSummary, readTurns, type Ask, type Line, type Proof, type Turn } from '../lib/ai';
import { askAgain, askQuestion, askSummary, clearTalk, stopAsk, writeLine } from '../lib/ask';
import type { Sentence } from '../lib/sentences';
import { useSync } from '../sync/sync';
import { IconButton, Menu, useLive, useStored } from '../ui/kit';
import { Rich } from '../ui/Rich';
import { Visual } from './Visual';

/** 근거를 누르면 PDF의 그 문장으로 간다 */
type Go = (proofs: Proof[], lang: Lang) => void;
type Props = { paper: Paper; files: PdfFile[]; compact: boolean; onProof: Go };

/** 부탁이 아직 끝나지 않았는지 */
const isOpen = (a: Ask | undefined): boolean => a?.state === 'wait' || a?.state === 'work';
function useNow(on: boolean) {
  const [now, set] = useState(Date.now());
  useEffect(() => { if (!on) return; set(Date.now()); const id = setInterval(() => set(Date.now()), 3000); return () => clearInterval(id); }, [on]);
  return now;
}
function useTexts(files: PdfFile[]) {
  return useLive(async () => {
    const out: Partial<Record<Lang, Sentence[]>> = {};
    for (const f of files) { const t = await db.texts.get(f.id); if (t) out[f.lang] = t.sentences; }
    return out;
  }, [files], {} as Partial<Record<Lang, Sentence[]>>);
}

/** 지금 부탁할 수 없는 까닭. 부탁할 수 있으면 빈 글이다. */
function useGate(paper: Paper): string {
  const s = useSync();
  if (paper.keepLocal) return '‘이 기기에만 보관’한 논문은 다른 기기나 AI에 보내지 않습니다.';
  if (s.phase !== 'on') return '설정에서 기기 간 동기화에 로그인하면, 켜져 있는 Mac이 내 AI 계정으로 요약과 답을 만들어 보냅니다.';
  return s.ai ? '' : 'Supabase의 SQL Editor에서 새 schema.sql을 한 번 실행하면 Mac에 부탁할 수 있습니다.';
}

/** 부탁이 어디까지 갔는지. 끝났으면 아무것도 보이지 않는다. */
function Progress({ ask, started }: { ask: Ask | undefined; started: boolean }) {
  const open = isOpen(ask), now = useNow(open), s = useSync();
  if (!ask || (!open && ask.state !== 'fail')) return null;
  const again = <button type="button" className="btn" onClick={() => void askAgain(ask)}>다시 부탁하기</button>;
  if (ask.state === 'fail') return <div className="ask bad" role="alert"><p>{ask.error || '답을 받지 못했습니다.'}</p>{again}</div>;
  const lost = ask.state === 'work' && now - Math.max(ask.beat ?? 0, ask.updatedAt) > 60_000, late = ask.state === 'wait' && now - ask.at > 20_000;
  const text = s.offline ? '인터넷에 연결되면 Mac에 보냅니다.' : lost ? 'Mac의 답이 끊겼습니다. Mac이 잠들었거나 앱이 꺼졌을 수 있습니다.' : ask.state === 'work' ? (started ? 'Mac이 쓰고 있습니다' : 'Mac이 논문을 읽고 있습니다')
    : late ? 'Mac을 기다리고 있습니다. Mac에서 Paper Notes를 켜면 답합니다. 이 화면은 닫아도 됩니다.' : 'Mac에 부탁했습니다';
  return <div className="ask" role="status">{!lost && <span className="spin" />}<p>{text}</p>{lost ? again : <button type="button" className="btn" onClick={() => void stopAsk(ask)}><Square />그만두기</button>}</div>;
}

/** 근거가 놓인 쪽. 같은 쪽의 문장은 하나로 묶는다. */
function Sources({ proofs, lang, texts, onProof }: { proofs: Proof[]; lang: Lang; texts: Partial<Record<Lang, Sentence[]>>; onProof: Go }) {
  const by = new Map<string, Proof[]>();
  for (const p of proofs) {
    const s = (texts[lang] && locate(p, texts[lang])) ?? Object.values(texts).map((l) => locate(p, l)).find(Boolean), name = s ? `${s.page + 1}쪽` : '근거';
    by.set(name, [...(by.get(name) ?? []), p]);
  }
  return <>{[...by].map(([name, list]) => <button key={name} type="button" className="src" title={list.map((p) => p.text).join('\n\n')} aria-label={`근거 ${name}`} onClick={() => onProof(list, lang)}>{name}</button>)}</>;
}

// ── 요약 ─────────────────────────────────────────────────────

export function SummaryView({ paper, files, compact, onProof }: Props) {
  const data = useLive(async () => ({ doc: readSummary(await db.summaries.get(paper.id)), ask: await db.asks.get(`${paper.id}:summary`), marks: alive(await db.marks.where('paperId').equals(paper.id).toArray()).length }), [paper.id], null as null | { doc: ReturnType<typeof readSummary>; ask?: Ask; marks: number });
  const texts = useTexts(files), gate = useGate(paper), [open, setOpen] = useState('');
  if (!data) return <div className="nt" />;
  const { doc, ask, marks } = data, busy = isOpen(ask), draft = busy ? (ask?.parts ?? []) : [];
  const make = (noted: boolean) => void askSummary(paper.id, noted);
  return (
    <div className="nt"><div className="doc ai">
      {!compact && <h2>{paper.title}</h2>}
      <div className="hd" style={compact ? { marginTop: 0 } : undefined}>
        <h3>AI 요약</h3>
        {doc && !busy && !gate && <Menu trigger={(o, on) => <button type="button" className="btn" aria-expanded={on} onClick={o}>다시 만들기<ChevronDown /></button>}>{(close) => <>
          <button disabled={!marks} onClick={() => { make(true); close(); }}>내 메모를 반영해 만들기</button><button onClick={() => { make(false); close(); }}>논문만 보고 만들기</button>
          <div className="cap2">내가 쓰거나 고친 줄은 남습니다</div></>}</Menu>}
      </div>
      {!doc && !busy && <p className="sec">논문의 핵심과 구현에 쓸 내용을 한국어 문서로 정리합니다. 줄마다 근거가 된 쪽을 답니다.</p>}
      {gate ? (!doc || !compact) && <p className="ask"><span>{gate}</span></p> : <Progress ask={ask} started={draft.length > 0} />}
      {!doc && !busy && !gate && ask?.state !== 'fail' && <div className="two2">
        {marks > 0 && <button type="button" className="btn prime" onClick={() => make(true)}>내 메모를 반영해 만들기</button>}
        <button type="button" className={`btn${marks ? '' : ' prime'}`} onClick={() => make(false)}>논문만 보고 만들기</button>
      </div>}
      {draft.length > 0 ? draft.map((p, i) => <section key={i}><h4>{p.title}</h4><ul>{p.lines.map((l, k) => <li key={k}><Rich text={l} open={i === draft.length - 1 && k === p.lines.length - 1} /></li>)}</ul></section>)
        : doc?.parts.filter((p) => p.lines.length).map((p) => <section key={p.id} aria-label={p.title}><h4>{p.title}</h4><ul>
          {p.lines.map((l, k) => <DocLine key={l.id} line={l} about={l.about && l.about !== p.lines[k - 1]?.about ? l.about : ''} editing={open === l.id} onEdit={(on) => setOpen(on ? l.id : '')} onSave={(t) => void writeLine(paper.id, l.id, t)}
            from={<Sources proofs={l.proofs} lang={doc.lang} texts={texts} onProof={onProof} />} />)}
        </ul></section>)}
      {doc && !draft.length && <p className="ter">{[doc.model, new Date(doc.at).toLocaleDateString('ko', { month: 'long', day: 'numeric' }), doc.noted ? '내 메모를 반영함' : '', doc.cut ? '논문이 길어 뒷부분은 빠짐' : ''].filter(Boolean).join(', ')}. AI가 틀릴 수 있으니 근거를 확인하세요.</p>}
    </div></div>
  );
}

function DocLine({ line, about, from, editing, onEdit, onSave }: { line: Line; about: string; from: React.ReactNode; editing: boolean; onEdit: (on: boolean) => void; onSave: (text: string) => void }) {
  return <>
    {about && <li className="abt">{about}</li>}
    <li className={line.kind ? 'kd2' : undefined}>
      {editing ? <LineField text={line.text} onDone={(t) => { onEdit(false); if (t !== null && t.trim() !== line.text) onSave(t); }} />
        : <><span>{line.kind && <b className={`lk ${line.kind}`}>{LINE_KINDS[line.kind]} </b>}<Rich text={line.text} />{from}</span><IconButton label="줄 고치기" onClick={() => onEdit(true)}><Pencil /></IconButton></>}
    </li>
  </>;
}
function LineField({ text, onDone }: { text: string; onDone: (t: string | null) => void }) {
  const [v, set] = useState(text), box = useRef<HTMLTextAreaElement>(null), out = useRef(false);
  const fit = () => { const e = box.current; if (e) { e.style.height = 'auto'; e.style.height = `${e.scrollHeight}px`; } };
  useEffect(() => { const e = box.current!; fit(); e.focus({ preventScroll: true }); e.setSelectionRange(e.value.length, e.value.length); }, []);
  const end = (t: string | null) => { if (!out.current) { out.current = true; onDone(t); } };
  return <textarea ref={box} className="field" value={v} aria-label="요약 줄" placeholder="비우면 이 줄을 지웁니다" onChange={(e) => { set(e.target.value); fit(); }} onBlur={() => end(v)}
    onKeyDown={(e) => { if (e.key === 'Enter' && !e.shiftKey && !e.nativeEvent.isComposing) { e.preventDefault(); end(v); } if (e.key === 'Escape') end(null); }} />;
}

// ── 묻기 ─────────────────────────────────────────────────────

const HELLO = ['이 논문이 새로 한 일은 무엇이야?', '방법을 그림으로 설명해 줘', '실험 결과에서 주의할 점은?'];

export function AskView({ paper, files, compact, onProof, quote, setQuote }: Props & { quote: string; setQuote: (q: string) => void }) {
  const data = useLive(async () => { const r = await db.talks.get(paper.id); return { turns: readTurns(r), lang: (r?.lang as Lang | undefined) ?? 'en', ask: await db.asks.get(`${paper.id}:ask`), marks: alive(await db.marks.where('paperId').equals(paper.id).toArray()).length }; }, [paper.id], null as null | { turns: Turn[]; lang: Lang; ask?: Ask; marks: number });
  const texts = useTexts(files), gate = useGate(paper), host = useRef<HTMLDivElement>(null), [noted, setNoted] = useStored('ai-notes', false);
  const turns = data?.turns ?? [], ask = data?.ask, busy = isOpen(ask), part = busy ? (ask?.text ?? '') : '', lang = files.some((f) => f.lang === 'en') ? 'en' : 'ko';
  useEffect(() => {
    const e = host.current, last = turns.at(-1);
    if (!e) return;
    // 그림은 뜬 뒤에 커진다. 그림이 든 답은 끝이 아니라 물음부터 보이게 하고 한 번 더 맞춘다.
    const q = last?.who === 'ai' && last.text.includes('```') ? [...e.querySelectorAll<HTMLElement>('.me')].at(-1) : null;
    const go = () => { e.scrollTop = q ? q.offsetTop - 12 : e.scrollHeight; };
    go();
    if (!q) return;
    const id = setTimeout(go, 700);
    return () => clearTimeout(id);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [turns.length, part, ask?.state, data === null]);
  const send = (text: string) => { void askQuestion(paper.id, text, quote, noted && !!data?.marks, lang); setQuote(''); };
  return (
    <div className="talk">
      <div className="nt" ref={host}><div className="doc ai">
        {!turns.length && data && <><div className="hd" style={compact ? { marginTop: 0 } : undefined}><h3>AI에 묻기</h3></div>
          <p className="sec">이 논문에 대해 궁금한 것을 물어보세요. 답마다 근거가 된 쪽을 알려 줍니다. PDF에서 문장을 고르고 ‘묻기’를 누르면 그 대목에 대해 물을 수 있습니다.</p>
          {!gate && <div className="two2 wrap">{HELLO.map((q) => <button key={q} type="button" className="btn" onClick={() => send(q)}>{q}</button>)}</div>}</>}
        {turns.map((t, i) => <TurnView key={t.id} turn={t} sign={t.by && t.by !== turns.slice(0, i).findLast((x) => x.by)?.by ? t.by : ''} lang={data!.lang} texts={texts} onProof={onProof} onAsk={i === turns.length - 1 && !gate && !busy ? send : undefined} />)}
        {part && <div className="ans"><Reply text={part} done={false} /></div>}
        {gate ? <p className="ask"><span>{gate}</span></p> : (busy || turns.at(-1)?.who === 'me') && <Progress ask={ask} started={!!part} />}
      </div></div>
      {!gate && <Composer busy={busy} quote={quote} dropQuote={() => setQuote('')} onSend={send} marks={data?.marks ?? 0} noted={noted} setNoted={setNoted} onClear={turns.length ? () => void clearTalk(paper.id) : undefined} />}
    </div>
  );
}

/** onAsk는 마지막 답에만 준다. 그림을 부탁하거나 고쳐 달라고 할 때 쓴다. */
function TurnView({ turn, sign, lang, texts, onProof, onAsk }: { turn: Turn; sign: string; lang: Lang; texts: Partial<Record<Lang, Sentence[]>>; onProof: Go; onAsk?: (text: string) => void }) {
  if (turn.who === 'me') return <div className="me">{turn.quote && <blockquote>{turn.quote}</blockquote>}<p>{turn.text}</p></div>;
  return <div className="ans">{sign && <small>{sign}</small>}<Reply text={turn.text} done from={(ids) => <Sources proofs={turn.proofs.filter((p) => ids.includes(p.n))} lang={lang} texts={texts} onProof={onProof} />} onFix={onAsk && ((e) => onAsk(`방금 그림에서 오류가 났어. 고쳐서 다시 그려 줘. 오류: ${e}`))} />
    {onAsk && !turn.stopped && !blocks(turn.text).some((b) => b.kind === 'visual') && <button type="button" className="btn" style={{ marginTop: 12 }} onClick={() => onAsk('방금 답을 그림으로 설명해 줘')}><ChartSpline />그림으로 보기</button>}{turn.stopped && <p className="ter">답을 받다가 멈췄습니다</p>}</div>;
}
function Reply({ text, done, from, onFix }: { text: string; done: boolean; from?: (ids: number[]) => React.ReactNode; onFix?: (error: string) => void }) {
  const list = useMemo(() => blocks(text, done), [text, done]);
  return <>{list.map((b, i) => (b.kind === 'visual' ? <Visual key={i} name={b.name!} html={b.text} open={!!b.open} done={done} onFix={onFix} /> : b.kind === 'code' ? <pre key={i}>{b.text}</pre> : <p key={i} className={b.kind === 'title' ? 'tt2' : b.kind === 'item' && !/^\d/.test(b.text) ? 'it' : undefined}><Rich text={b.text} open={!done && i === list.length - 1} />{from?.(b.ids)}</p>))}</>;
}

function Composer({ busy, quote, dropQuote, onSend, marks, noted, setNoted, onClear }: { busy: boolean; quote: string; dropQuote: () => void; onSend: (t: string) => void; marks: number; noted: boolean; setNoted: (v: boolean) => void; onClear?: () => void }) {
  const [v, set] = useState(''), box = useRef<HTMLTextAreaElement>(null), fine = matchMedia('(pointer:fine)').matches;
  const fit = () => { const e = box.current; if (e) { e.style.height = 'auto'; e.style.height = `${Math.min(e.scrollHeight, 180)}px`; } };
  useEffect(fit, [v]);
  useEffect(() => { if (quote) box.current?.focus({ preventScroll: true }); }, [quote]);
  const send = () => { const t = v.trim(); if (!t || busy) return; onSend(t); set(''); };
  return (
    <form className="cmp" onSubmit={(e) => { e.preventDefault(); send(); }}>
      <div className="cin">
        {quote && <div className="cq"><blockquote>{quote}</blockquote><IconButton label="고른 대목 빼기" onClick={dropQuote}><X /></IconButton></div>}
        <div className="cr"><textarea ref={box} rows={1} value={v} aria-label="논문에 대해 묻기" placeholder="논문에 대해 묻기" onChange={(e) => set(e.target.value)}
          onKeyDown={(e) => { if (e.key === 'Enter' && !e.shiftKey && !e.nativeEvent.isComposing && (fine || e.metaKey || e.ctrlKey)) { e.preventDefault(); send(); } }} />
          <button type="submit" className="ib go" aria-label="보내기" title="보내기" disabled={!v.trim() || busy}><ArrowUp /></button></div>
      </div>
      <div className="cb">
        {marks > 0 ? <label className="chk"><input type="checkbox" checked={noted} onChange={(e) => setNoted(e.target.checked)} />내 표시와 메모도 함께 보내기</label> : <span />}
        {onClear && <Menu trigger={(o, on) => <IconButton label="대화 메뉴" aria-expanded={on} onClick={o}><Ellipsis /></IconButton>}>{(close) => <button style={{ color: 'var(--red)' }} onClick={() => { onClear(); close(); }}>대화 지우기</button>}</Menu>}
      </div>
    </form>
  );
}

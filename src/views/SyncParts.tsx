import { Cloud, CloudAlert, CloudOff, LogOut, RefreshCw } from 'lucide-react';
import { useEffect, useState } from 'react';
import { config, isBuilt, round, signIn, signOut, useSync, type SyncState } from '../sync/sync';

function status(s: SyncState): string {
  const left = s.pending ? `보낼 변경 ${s.pending}개` : '';
  if (s.phase === 'out') return ['로그인 필요', left].filter(Boolean).join(', ');
  if (s.offline) return ['연결 안 됨', left].filter(Boolean).join(', ');
  if (s.error) return ['동기화 멈춤', left].filter(Boolean).join(', ');
  return s.pending ? left : s.at ? '동기화됨' : '동기화하는 중';
}
const Icon = ({ s }: { s: SyncState }) => (s.offline ? <CloudOff /> : s.phase === 'out' || s.error ? <CloudAlert /> : <Cloud />);

/** 사이드바 아래의 한 줄. 누르면 설정이 열린다. */
export function SyncRow({ onOpen }: { onOpen: () => void }) {
  const s = useSync();
  if (s.phase === 'off') return null;
  return <div className="syncrow"><button type="button" className="sr1" onClick={onOpen}><Icon s={s} /><span className="nm">{status(s)}</span></button></div>;
}

/** 사이드바를 닫고 읽는 동안에도 보내지 못한 변경이 있으면 알린다. */
export function SyncChip({ onOpen }: { onOpen: () => void }) {
  const s = useSync(), stuck = s.phase !== 'off' && s.pending > 0 && (s.offline || !!s.error || s.phase === 'out'), [show, setShow] = useState(false);
  useEffect(() => { if (!stuck) { setShow(false); return; } const id = setTimeout(() => setShow(true), 4000); return () => clearTimeout(id); }, [stuck]);
  return show ? <button type="button" className="syncchip glass" onClick={onOpen}><Icon s={s} />{status(s)}</button> : null;
}

export function SyncSection() {
  const s = useSync(), saved = config();
  const [v, set] = useState({ url: saved?.url ?? '', key: saved?.key ?? '', email: '', password: '' }), [wait, setWait] = useState(false), [error, setError] = useState('');
  if (s.phase === 'on') return (
    <div className="opt"><div><strong>기기 간 동기화</strong>
      <p>{s.email}, {status(s)}{s.at ? `. 마지막으로 맞춘 때 ${new Date(s.at).toLocaleString('ko', { month: 'long', day: 'numeric', hour: 'numeric', minute: '2-digit' })}` : ''}</p>
      {s.error && <p role="alert" className="err">{s.error}</p>}</div>
      <div className="two2"><button className="btn" disabled={s.busy} onClick={() => void round(true)}><RefreshCw />지금 맞추기</button><button className="btn" onClick={() => void signOut()}><LogOut />로그아웃</button></div></div>
  );
  const field = (k: keyof typeof v, name: string, more: React.InputHTMLAttributes<HTMLInputElement>) => <><label className="t" htmlFor={`s-${k}`}>{name}</label><input id={`s-${k}`} className="in" required value={v[k]} onChange={(e) => set({ ...v, [k]: e.target.value })} {...more} /></>;
  return (
    <form className="opt col" onSubmit={async (e) => { e.preventDefault(); setWait(true); setError(''); const x = await signIn({ url: v.url.trim().replace(/\/+$/, ''), key: v.key.trim() }, v.email.trim(), v.password); setWait(false); setError(x); if (!x) set({ ...v, password: '' }); }}>
      <div><strong>기기 간 동기화</strong><p>내 Supabase 계정에 로그인하면 Mac과 iPad에서 같은 논문과 메모를 봅니다. 로그인하지 않으면 자료는 이 기기에만 있습니다.</p></div>
      {!isBuilt && <>{field('url', '프로젝트 주소', { type: 'url', placeholder: 'https://….supabase.co', autoComplete: 'off' })}{field('key', '공개 키', { placeholder: 'sb_publishable_…', autoComplete: 'off', spellCheck: false })}</>}
      {field('email', '이메일', { type: 'email', autoComplete: 'username' })}{field('password', '비밀번호', { type: 'password', autoComplete: 'current-password' })}
      {error && <p role="alert" className="err">{error}</p>}
      <div className="f"><button className="btn prime" disabled={wait}>{wait ? '로그인하는 중' : '로그인'}</button></div>
    </form>
  );
}

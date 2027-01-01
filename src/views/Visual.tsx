import { Maximize2 } from 'lucide-react';
import { memo, useEffect, useRef, useState } from 'react';
import { page } from '../lib/visual';
import { IconButton, Sheet } from '../ui/kit';

/**
 * 그림이 도는 틀. sandbox로 출처를 없애 이 앱의 자료에 닿지 못하게 하고, 네트워크는 틀 안의 규칙(CSP)이 막는다.
 * Safari에서는 틀이 앱과 같은 곳에서 돌아 그림이 멈추면 앱도 멈춘다. 켜기 전에 적어 두고 잘 켜지면 지워서, 다시 열었을 때 같은 그림을 저절로 켜지 않는다.
 */
const KEY = 'visual-starting';
const hash = (s: string) => { let h = 7; for (let i = 0; i < s.length; i++) h = (h * 31 + s.charCodeAt(i)) | 0; return `${h}:${s.length}`; };
const stuck = (() => { try { const k = localStorage.getItem(KEY); localStorage.removeItem(KEY); return k; } catch { return null; } })();
const mark = (k: string | null) => { try { if (k) localStorage.setItem(KEY, k); else localStorage.removeItem(KEY); } catch { /* 저장 공간을 못 써도 그림은 뜬다 */ } };

function Frame({ html, name, onError }: { html: string; name: string; onError: (e: string) => void }) {
  const [height, setHeight] = useState(0), box = useRef<HTMLIFrameElement>(null), key = hash(html), [held, setHeld] = useState(stuck === key);
  useEffect(() => {
    if (held) return;
    mark(key);
    const hear = (e: MessageEvent) => {
      if (e.source !== box.current?.contentWindow) return;
      const m = (e.data as { visual?: { height?: number; error?: string; ready?: boolean } } | null)?.visual;
      if (typeof m?.height === 'number') setHeight(Math.min(m.height, 2400));
      if (typeof m?.error === 'string') onError(m.error);
      // 켜진 뒤 잠시 더 살아 있으면 괜찮은 그림이다
      if (m?.ready) setTimeout(() => mark(null), 1500);
    };
    addEventListener('message', hear);
    return () => { removeEventListener('message', hear); mark(null); };
  }, [held, key, onError]);
  if (held) return <div className="vmsg"><span>지난번에 이 그림을 켜다가 멈췄습니다.</span><button type="button" className="btn" onClick={() => setHeld(false)}>다시 켜기</button></div>;
  return <iframe ref={box} title={name} sandbox="allow-scripts" srcDoc={page(html)} scrolling="no" style={{ height: Math.max(height, 40) }} />;
}

/** AI가 답에 넣은 그림. 눌러 보고 움직여 볼 수 있다. */
export const Visual = memo(function Visual({ name, html, open, done, onFix }: { name: string; html: string; open: boolean; done: boolean; onFix?: (error: string) => void }) {
  const [error, setError] = useState(''), [large, setLarge] = useState(false);
  return (
    <figure className="vis">
      <figcaption><span>{name}</span>{!open && <IconButton label="크게 보기" onClick={() => setLarge(true)}><Maximize2 /></IconButton>}</figcaption>
      {open ? <div className="vmsg" role="status">{done ? '그림을 다 받지 못했습니다' : <><span className="spin" />그림을 그리고 있습니다</>}</div> : <Frame html={html} name={name} onError={setError} />}
      {error && <div className="vmsg"><span>그림의 일부가 움직이지 않습니다</span>{onFix && <button type="button" className="btn" onClick={() => onFix(error)}>고쳐 달라고 하기</button>}</div>}
      {large && <Sheet title={name} wide onClose={() => setLarge(false)}><div className="vis big"><Frame html={html} name={name} onError={() => {}} /></div><div className="f"><button className="btn prime" onClick={() => setLarge(false)}>닫기</button></div></Sheet>}
    </figure>
  );
}, (a, b) => a.name === b.name && a.open === b.open && a.done === b.done && (a.open || a.html === b.html) && !a.onFix === !b.onFix);

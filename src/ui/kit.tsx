import { liveQuery } from 'dexie';
import { createPortal } from 'react-dom';
import { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from 'react';

/** IndexedDB의 값이 바뀌면 다시 그린다. */
export function useLive<T>(query: () => Promise<T>, deps: unknown[], initial: T): T {
  const [value, setValue] = useState(initial);
  useEffect(() => {
    const sub = liveQuery(query).subscribe({ next: setValue, error: (e) => console.error(e) });
    return () => sub.unsubscribe();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, deps);
  return value;
}

/** 기기마다 기억하는 보기 설정 */
export function useStored<T>(key: string, initial: T): [T, (v: T) => void] {
  const [value, set] = useState<T>(() => {
    try { const raw = localStorage.getItem(key); return raw === null ? initial : (JSON.parse(raw) as T); } catch { return initial; }
  });
  return [value, (v) => { set(v); try { localStorage.setItem(key, JSON.stringify(v)); } catch { /* 저장 공간을 못 써도 화면은 동작한다 */ } }];
}

export function IconButton({ label, children, keys, ...rest }: { label: string; keys?: string; children: ReactNode } & React.ButtonHTMLAttributes<HTMLButtonElement>) {
  return <button type="button" className="ib" aria-label={label} title={keys ? `${label} (${keys})` : label} {...rest}>{children}</button>;
}

export function Segmented<T extends string>({ value, options, onChange, label }: { value: T | null; options: { id: T; name: string }[]; onChange: (v: T) => void; label: string }) {
  return (
    <div className="seg" role="group" aria-label={label}>
      {options.map((o) => <button key={o.id} type="button" aria-pressed={o.id === value} onClick={() => onChange(o.id)}>{o.name}</button>)}
    </div>
  );
}

/** 누른 단추 가까이에 뜨는 메뉴. 한 번에 하나만 열리고, 바깥을 누르거나 Esc를 누르면 닫힌다. */
export function Menu({ trigger, children, align = 'end' }: { trigger: (open: () => void, isOpen: boolean) => ReactNode; children: (close: () => void) => ReactNode; align?: 'start' | 'end' }) {
  const [open, setOpen] = useState(false);
  const host = useRef<HTMLSpanElement>(null), box = useRef<HTMLDivElement>(null);
  const [at, setAt] = useState<{ left: number; top: number } | null>(null);
  useLayoutEffect(() => {
    if (!open || !host.current || !box.current) return;
    const b = host.current.getBoundingClientRect(), m = box.current.getBoundingClientRect();
    const left = align === 'end' ? b.right - m.width : b.left;
    const below = b.bottom + 6, top = below + m.height > innerHeight - 8 ? Math.max(8, b.top - m.height - 6) : below;
    setAt({ left: Math.max(8, Math.min(left, innerWidth - m.width - 8)), top });
    box.current.querySelector<HTMLElement>('button:enabled,input')?.focus({ preventScroll: true });
  }, [open, align]);
  useEffect(() => {
    if (!open) return;
    const away = (e: PointerEvent) => { if (!box.current?.contains(e.target as Node) && !host.current?.contains(e.target as Node)) setOpen(false); };
    const key = (e: KeyboardEvent) => {
      if (e.key === 'Escape') { setOpen(false); host.current?.querySelector('button')?.focus(); return; }
      if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp') return;
      e.preventDefault();
      const items = [...(box.current?.querySelectorAll<HTMLElement>('button:enabled') ?? [])], i = items.indexOf(document.activeElement as HTMLElement);
      items[(i + (e.key === 'ArrowDown' ? 1 : -1) + items.length) % items.length]?.focus();
    };
    addEventListener('pointerdown', away, true); addEventListener('keydown', key);
    return () => { removeEventListener('pointerdown', away, true); removeEventListener('keydown', key); };
  }, [open]);
  return (
    <span ref={host} style={{ display: 'inline-flex' }}>
      {trigger(() => { setAt(null); setOpen(!open); }, open)}
      {open && createPortal(<div ref={box} className="menu glass" role="menu" style={at ?? { left: 0, top: 0, visibility: 'hidden' }}>{children(() => setOpen(false))}</div>, document.body)}
    </span>
  );
}

export function Sheet({ title, onClose, wide, children }: { title: string; onClose: () => void; /** 그림처럼 넓게 볼 것 */ wide?: boolean; children: ReactNode }) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => { ref.current?.showModal(); }, []);
  return (
    <dialog ref={ref} className={wide ? 'wide' : undefined} aria-label={title} onClose={onClose} onClick={(e) => { if (e.target === ref.current) ref.current.close(); }}>
      <div className="sh"><h2>{title}</h2>{children}</div>
    </dialog>
  );
}

type Toast = { text: string; action?: { name: string; run: () => void } };
let show: (t: Toast | null) => void = () => {};
export const toast = (t: Toast) => show(t);
export function Toasts() {
  const [t, set] = useState<Toast | null>(null);
  useEffect(() => { show = set; }, []);
  useEffect(() => { if (!t) return; const id = setTimeout(() => set(null), t.action ? 9000 : 4500); return () => clearTimeout(id); }, [t]);
  return t && <div className="toast glass" role="status"><span>{t.text}</span>{t.action && <button className="link" onClick={() => { t.action!.run(); set(null); }}>{t.action.name}</button>}</div>;
}

export const mod = /Mac|iPad|iPhone/.test(navigator.userAgent) ? '⌘' : 'Ctrl+';

import { useSyncExternalStore } from 'react';

/** 창마다 주소가 있다. 라이브러리와 그래프는 앱 전체, 읽기·노트·연결은 논문 하나에 속한다. */
export type Tab = 'read' | 'note' | 'links';
export type Route =
  | { view: 'library'; filter: string }
  | { view: 'graph'; folder?: string }
  | { view: 'paper'; id: string; tab: Tab; both: boolean };

export function parse(hash: string): Route {
  const [path, query = ''] = hash.replace(/^#\/?/, '').split('?');
  const [a, b, c] = path.split('/').map(decodeURIComponent), q = new URLSearchParams(query);
  if (a === 'graph') return { view: 'graph', folder: q.get('folder') ?? undefined };
  if (a === 'paper' && b) return { view: 'paper', id: b, tab: c === 'note' || c === 'links' ? c : 'read', both: q.get('with') === 'note' };
  return { view: 'library', filter: b || 'all' };
}

export function url(r: Route): string {
  if (r.view === 'graph') return `#/graph${r.folder ? `?folder=${encodeURIComponent(r.folder)}` : ''}`;
  if (r.view === 'paper') return `#/paper/${r.id}/${r.tab}${r.both ? '?with=note' : ''}`;
  return `#/library/${encodeURIComponent(r.filter)}`;
}

export const go = (r: Route, replace = false) => { if (replace) location.replace(url(r)); else location.hash = url(r); };
const on = (f: () => void) => { addEventListener('hashchange', f); return () => removeEventListener('hashchange', f); };
let last = { hash: '\0', route: parse('') };
const read = () => (last.hash === location.hash ? last.route : (last = { hash: location.hash, route: parse(location.hash) }).route);
export const useRoute = () => useSyncExternalStore(on, read);

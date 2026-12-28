// 앱 파일을 기기에 저장해 연결이 없어도 열리게 한다. 논문과 메모는 IndexedDB에 있다.
const CACHE = 'paper-notes-v2', HOME = new URL('./', self.registration.scope).href;
self.addEventListener('install', (e) => e.waitUntil(caches.open(CACHE).then((c) => c.add(new Request(HOME, { cache: 'reload' }))).then(() => self.skipWaiting())));
self.addEventListener('activate', (e) => e.waitUntil(caches.keys().then((ks) => Promise.all(ks.filter((k) => k.startsWith('paper-notes-') && k !== CACHE).map((k) => caches.delete(k)))).then(() => self.clients.claim())));
self.addEventListener('fetch', (e) => {
  // 이 앱의 파일만 저장한다. 서버와 주고받는 것은 건드리지 않는다.
  if (e.request.method !== 'GET' || !e.request.url.startsWith(HOME)) return;
  if (e.request.mode === 'navigate') {
    e.respondWith(fetch(e.request).then((r) => { if (r.ok) { const copy = r.clone(); caches.open(CACHE).then((c) => c.put(HOME, copy)); } return r; }).catch(() => caches.match(HOME)));
    return;
  }
  e.respondWith(caches.match(e.request).then((hit) => hit ?? fetch(e.request).then((r) => { if (r.ok) { const copy = r.clone(); caches.open(CACHE).then((c) => c.put(e.request, copy)); } return r; })));
});

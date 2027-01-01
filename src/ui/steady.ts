/**
 * iPad에서 앱처럼 화면을 고정한다. Safari는 끝까지 민 목록을 더 밀면 페이지 전체를 당기고, 키보드가 오르면 페이지를 밀어 올린다.
 * 페이지는 움직이지 않게 하고 목록과 노트 안에서만 굴러가게 한다. 나머지는 app.css의 '화면 고정'에 있다.
 */
const typing = (e: Element | null): e is HTMLElement => e instanceof HTMLElement && (e.isContentEditable || e.matches('textarea,input:not([type=checkbox],[type=radio],[type=range],[type=file],[type=button])'));

/** 이 자리에서 그 방향으로 굴러갈 수 있는 것이 있는지 */
function scrolls(from: Element | null, sideways: boolean): boolean {
  for (let e = from; e && e !== document.body; e = e.parentElement) {
    const s = getComputedStyle(e), flow = sideways ? s.overflowX : s.overflowY;
    if ((flow === 'auto' || flow === 'scroll') && (sideways ? e.scrollWidth > e.clientWidth + 1 : e.scrollHeight > e.clientHeight + 1)) return true;
  }
  return false;
}

export function keepSteady() {
  let start: { x: number; y: number; on: Element | null } | null = null, free: boolean | null = null;
  addEventListener('touchstart', (e) => { const t = e.touches[0]; start = { x: t.clientX, y: t.clientY, on: e.target as Element }; free = null; }, { passive: true });
  // 굴러갈 것이 없는 곳을 밀면 페이지가 대신 움직인다. 그 전에 막는다. PDF는 손가락을 직접 다루므로 막아도 그대로 움직인다.
  addEventListener('touchmove', (e) => {
    if (!e.cancelable || !start) return;
    if (e.touches.length > 1) { e.preventDefault(); return; }
    if (free === null) {
      const t = e.touches[0], dx = Math.abs(t.clientX - start.x), dy = Math.abs(t.clientY - start.y);
      // 쓰고 있는 글 칸에서는 커서를 옮기는 손짓을 건드리지 않는다
      free = (typing(start.on) && start.on === document.activeElement) || scrolls(start.on, dx > dy);
    }
    if (!free) e.preventDefault();
  }, { passive: false });
  // Safari가 따로 알리는 두 손가락 확대. 트랙패드만 있는 컴퓨터에서는 그대로 둔다.
  if (navigator.maxTouchPoints > 1) for (const name of ['gesturestart', 'gesturechange']) addEventListener(name, (e) => e.preventDefault(), { passive: false });

  const view = window.visualViewport, root = document.documentElement;
  if (!view) return;
  let up = false;
  const fit = () => {
    const seen = Math.round(view.height * view.scale), covered = Math.max(innerHeight, root.clientHeight) - seen;
    // 키보드가 가린 만큼 앱의 높이를 줄인다. 하드웨어 키보드의 얇은 막대는 그냥 둔다.
    if (covered > 120 && typing(document.activeElement)) {
      root.style.setProperty('--vh', `${seen}px`);
      if (!up) { up = true; requestAnimationFrame(() => requestAnimationFrame(show)); }
    } else if (up || root.style.getPropertyValue('--vh')) { up = false; root.style.removeProperty('--vh'); }
    if (view.offsetTop > 0 || scrollY > 0) window.scrollTo(0, 0);
    // 그래도 밀린 채면 앱을 보이는 자리로 따라 내린다
    requestAnimationFrame(() => { if (up && view.scale < 1.01 && view.offsetTop > 1) root.style.setProperty('--vt', `${Math.round(view.offsetTop)}px`); else root.style.removeProperty('--vt'); });
  };
  /** 쓰던 칸이 보이게 한다. PDF 위의 메모 카드는 PDF를 옮겨야 하므로 따로 알린다. */
  const show = () => { const e = document.activeElement; if (typing(e)) { if (e.closest('.pdf')) dispatchEvent(new Event('keyboard')); else e.scrollIntoView({ block: 'nearest' }); } };
  view.addEventListener('resize', fit); view.addEventListener('scroll', fit);
  // 키보드가 내려간 뒤에도 페이지가 밀린 채로 남는 일이 있다
  addEventListener('focusout', () => setTimeout(fit, 60)); addEventListener('orientationchange', () => setTimeout(fit, 300));
}

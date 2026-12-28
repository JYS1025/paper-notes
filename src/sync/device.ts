import { uid } from '../db';

/** 읽던 자리를 기기마다 적어 두려고 쓰는 이름 */
export const device = (() => {
  const ua = navigator.userAgent, name = /iPad/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1) ? 'iPad' : /iPhone/.test(ua) ? 'iPhone' : /Mac/.test(ua) ? 'Mac' : '다른 기기';
  try {
    const id = localStorage.getItem('device') ?? uid().slice(0, 8);
    localStorage.setItem('device', id);
    return { id, name };
  } catch { return { id: 'unknown', name }; }
})();

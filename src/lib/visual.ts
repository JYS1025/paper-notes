/**
 * AI가 답에 넣는 그림. HTML 조각을 받아, 바깥과 끊어진 틀에 넣어 보여 준다.
 * Mac 앱의 Visual.swift와 같은 틀을 쓴다. 한쪽을 고치면 다른 쪽도 고친다(tests/ai.test.ts가 견준다).
 */
export const HEAD = `<!doctype html><html lang="ko"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:; form-action 'none'; base-uri 'none'">
<style>
:root{color-scheme:light dark;--bg:light-dark(#fff,#1c1c1e);--fg:light-dark(#1d1d1f,#f5f5f7);--fg2:light-dark(#5c5c64,#b3b3bb);--line:light-dark(#d4d4da,#4a4a4e);--fill:light-dark(#f1f1f6,#2c2c2f);
--blue:light-dark(#0070e0,#4aa3ff);--green:light-dark(#1f8a3d,#5fd080);--orange:light-dark(#b85c00,#ffb155);--red:light-dark(#cf1f2e,#ff7b74);--purple:light-dark(#7a3fc4,#c59bff);--teal:light-dark(#007a80,#5cd0d6);
--blue-soft:light-dark(#dcebfd,#16324f);--green-soft:light-dark(#dcf3e1,#173a22);--orange-soft:light-dark(#fdebd6,#45301a);--red-soft:light-dark(#fce0e0,#4a2222);--purple-soft:light-dark(#ece0fa,#36244d);--teal-soft:light-dark(#d8f1f2,#16393b)}
*{box-sizing:border-box}
html,body{margin:0;background:var(--bg);color:var(--fg);font:14px/1.5 -apple-system,BlinkMacSystemFont,'Apple SD Gothic Neo',system-ui,sans-serif;overflow:hidden;word-break:keep-all;overflow-wrap:anywhere;-webkit-text-size-adjust:100%}
#v{padding:14px;overflow-x:auto}#v>:last-child{margin-bottom:0}
svg{display:block;width:100%;max-width:620px;height:auto;margin-inline:auto}svg text{font-family:inherit;fill:var(--fg)}
h1,h2,h3{font-size:15px;line-height:1.4;margin:0 0 8px}p{margin:0 0 8px}
button{font:inherit;font-weight:500;color:var(--fg);background:var(--fill);border:0;border-radius:999px;min-height:32px;padding:4px 14px}button:disabled{opacity:.4}button.on,button[aria-pressed=true],button[aria-selected=true]{background:var(--blue);color:light-dark(#fff,#06213c);font-weight:600}
input[type=range]{width:100%;height:28px;margin:0;accent-color:var(--blue)}select,input[type=number]{font:inherit;color:inherit;background:var(--fill);border:0;border-radius:8px;min-height:32px;padding:4px 10px}
table{border-collapse:collapse;width:100%}th,td{padding:6px 8px;border-bottom:1px solid var(--line);text-align:left;vertical-align:top}th{color:var(--fg2);font-weight:600}
:focus-visible{outline:3px solid color-mix(in srgb,var(--blue) 55%,transparent);outline-offset:1px}
@media (pointer:coarse){button,select,input[type=number]{min-height:44px}input[type=range]{height:44px}html,body{font-size:15px}}
@media (prefers-reduced-motion:reduce){*{animation-duration:.01s!important;transition-duration:.01s!important}}
</style>
<script>(()=>{
const post=(m)=>{try{window.webkit.messageHandlers.visual.postMessage(m)}catch{}if(parent!==window)parent.postMessage({visual:m},'*')};
for(const k of ['open','RTCPeerConnection','webkitRTCPeerConnection','WebSocket','WebTransport','EventSource'])try{Object.defineProperty(window,k,{value:undefined})}catch{}
addEventListener('error',(e)=>post({error:String(e.message||'').slice(0,300)}));addEventListener('unhandledrejection',(e)=>post({error:String(e.reason).slice(0,300)}));
let last=0,times=[];const size=()=>{const v=document.getElementById('v');if(!v)return;const h=Math.ceil(Math.max(v.getBoundingClientRect().height,v.scrollHeight)),now=Date.now();if(Math.abs(h-last)<1)return;times=times.filter((t)=>now-t<1000);if(times.length>20)return;times.push(now);last=h;post({height:h})};
addEventListener('DOMContentLoaded',()=>{size();new ResizeObserver(size).observe(document.getElementById('v'));post({ready:true})});
})()</script></head><body><div id="v">`;
export const page = (html: string) => `${HEAD}\n${html}\n</div></body></html>`;

const OPEN = /^```\s*(?:visual|html|svg)\b[ \t]*(.*)$/;
/** 그림이 시작하는 줄이면 그 이름. 이름을 잘못 적은 html과 svg도 그림으로 본다. */
export const visualTitle = (fence: string): string | null => { const m = fence.trim().match(OPEN); return m && (m[1].trim() || '그림'); };

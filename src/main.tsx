import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { App } from './App';
import { refreshTexts } from './lib/library';
import { startSync } from './sync/sync';
import { keepSteady } from './ui/steady';
import './ui/tokens.css';
import './ui/app.css';

keepSteady();
createRoot(document.getElementById('root')!).render(<StrictMode><App /></StrictMode>);
void refreshTexts().catch((e) => console.error('저장된 논문의 글을 다시 읽지 못했습니다.', e)).then(startSync).catch((e) => console.error('동기화를 시작하지 못했습니다.', e));
if ('serviceWorker' in navigator && import.meta.env.PROD) navigator.serviceWorker.register('./sw.js');
if (import.meta.env.DEV) void import('./dev');

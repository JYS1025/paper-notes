import { defineConfig, loadEnv } from 'vite';
import react from '@vitejs/plugin-react';

export default defineConfig(({ mode }) => {
  const server = loadEnv(mode, process.cwd()).VITE_SUPABASE_URL;
  // 앱이 연결할 수 있는 곳을 내 서버로 묶는다. PDF에 이상한 것이 들어 있어도 자료가 다른 곳으로 나가지 못한다.
  const policy = [
    "default-src 'self'", "script-src 'self' 'wasm-unsafe-eval' blob:", "worker-src 'self' blob:", "style-src 'self' 'unsafe-inline'", "img-src 'self' blob: data:", "font-src 'self' data: blob:",
    `connect-src 'self' blob: data: ${server || 'https://*.supabase.co'}`, "object-src 'none'", "base-uri 'self'", "form-action 'self'",
  ].join('; ');
  return {
    // 어느 주소 아래에 올려도 되게 상대 경로를 쓴다
    base: './',
    plugins: [react(), { name: 'policy', apply: 'build', transformIndexHtml: () => [{ tag: 'meta', attrs: { 'http-equiv': 'Content-Security-Policy', content: policy }, injectTo: 'head-prepend' as const }] }],
    server: { port: 5178, strictPort: true }, build: { target: 'safari18' },
  };
});

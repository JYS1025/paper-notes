// 시험용 ChatGPT. 로그인, 표 갱신, 모델 목록, 답 받기를 흉내 낸다. 진짜 OpenAI에는 아무것도 보내지 않는다.
// node tests/server/chatgpt.ts 54380
import { createHash, generateKeyPairSync, randomUUID, sign } from 'node:crypto';
import { createServer } from 'node:http';

const port = Number(process.argv[2] ?? 54380), base = `http://127.0.0.1:${port}`, PLAN = 'chatgpt.tokens.use.direct';
const { publicKey, privateKey } = generateKeyPairSync('rsa', { modulusLength: 2048 }), kid = 'test-key';
const b64 = (v: unknown) => Buffer.from(typeof v === 'string' ? v : JSON.stringify(v)).toString('base64url');
/** 시험이 바꾸는 상태 */
const now = { mode: 'ok', plan: true, consent: false, code: 0, renewed: 0, revoked: 0, asks: [] as Record<string, unknown>[], logins: [] as Record<string, string>[], script: '' };
let client = '', refresh = '', access = '', codes = new Map<string, Record<string, string>>();

const token = (nonce: string, bad = '') => { const t = Math.floor(Date.now() / 1000), head = b64({ alg: 'RS256', kid, typ: 'JWT' }), body = b64({ iss: bad === 'iss' ? 'https://evil.test' : base, aud: bad === 'aud' ? 'oaiapp_other' : [client], sub: 'user-test', email: 'me@example.test', iat: t, exp: bad === 'exp' ? t - 600 : t + 3600, nonce: bad === 'nonce' ? 'other' : nonce }); const s = sign('RSA-SHA256', Buffer.from(`${head}.${body}`), privateKey); if (bad === 'sign') s[8] ^= 1; return `${head}.${body}.${s.toString('base64url')}`; };
const issue = () => { refresh = `rt_${randomUUID()}`; access = `at_${randomUUID()}`; return { access_token: access, refresh_token: refresh, token_type: 'Bearer', expires_in: now.mode === 'short' ? 1 : 3600, scope: ['openid', 'profile', 'email', 'offline_access', 'resource.invoke', ...(now.plan ? [PLAN] : [])].join(' ') }; };

createServer(async (req, res) => {
  const u = new URL(req.url!, base), chunks: Buffer[] = []; for await (const c of req) chunks.push(c as Buffer);
  const raw = Buffer.concat(chunks).toString(), form = Object.fromEntries(new URLSearchParams(raw)), json = (v: unknown, s = 200) => { res.writeHead(s, { 'content-type': 'application/json' }); res.end(JSON.stringify(v)); }, fail = (code: string, s: number, param?: string) => json({ error: { code, message: code, param } }, s);
  const p = u.pathname, bearer = req.headers.authorization === `Bearer ${access}` && !!access;
  if (p === '/test') { if (req.method === 'POST') Object.assign(now, JSON.parse(raw)); return json(now); }
  if (p === '/.well-known/jwks.json') return json({ keys: [{ ...publicKey.export({ format: 'jwk' }), kid, use: 'sig', alg: 'RS256' }] });
  if (p === '/api/accounts/authorize') {
    const q = Object.fromEntries(u.searchParams); now.logins.push(q); const to = new URL(q.redirect_uri), back = (v: Record<string, string>) => { for (const [k, x] of Object.entries(v)) to.searchParams.set(k, x); res.writeHead(302, { location: to.href }); res.end(); };
    if (now.mode === 'deny') return back({ error: 'access_denied', state: q.state }); if (now.mode === 'state') return back({ code: 'x', state: 'other' });
    const first = q.client_id === 'dynamic_agent_client'; if (first) client = `oaiapp_${randomUUID().slice(0, 8)}`; else if (q.client_id !== client && client) return back({ error: 'unauthorized_client', state: q.state }); else client = q.client_id;
    if (q.prompt === 'consent') now.plan = true;
    const code = `code_${++now.code}`; codes.set(code, q); return back({ code, state: q.state, ...(first ? { client_id: client } : {}) });
  }
  if (p === '/api/accounts/oauth/token') {
    if (form.grant_type === 'authorization_code') { const q = codes.get(form.code); codes.delete(form.code); if (!q || form.client_id !== client || form.redirect_uri !== q.redirect_uri || createHash('sha256').update(form.code_verifier).digest('base64url') !== q.code_challenge) return json({ error: 'invalid_grant' }, 400); return json({ ...issue(), id_token: token(q.nonce, now.mode.startsWith('bad-') ? now.mode.slice(4) : '') }); }
    if (form.refresh_token !== refresh || form.client_id !== client) return json({ error: 'refresh_token_reused' }, 400); now.renewed++; await new Promise((r) => setTimeout(r, 60)); return json(issue());
  }
  if (p === '/api/accounts/oauth/revoke') { if (now.mode === 'norevoke') return json({}, 503); now.revoked++; refresh = access = ''; res.writeHead(200); return res.end(); }
  if (p === '/v1/models') return bearer ? json({ models: [{ slug: 'gpt-test-large', display_name: 'GPT Test', visibility: 'list' }, { slug: 'gpt-test-small', display_name: 'GPT Test mini', visibility: 'list' }, { slug: 'hidden', display_name: 'Hidden', visibility: 'hide' }] }) : fail('subscription_sharing_invalid_user', 401);
  if (p === '/v1/responses') {
    if (!bearer) return fail('subscription_sharing_invalid_user', 401); const b = JSON.parse(raw); now.asks.push(b);
    if (b.store !== false || b.stream !== true || !Array.isArray(b.input)) return fail('subscription_sharing_unsupported_capability', 400, 'store'); const extra = Object.keys(b).find((k) => !['model', 'instructions', 'input', 'store', 'stream'].includes(k)); if (extra) return fail('subscription_sharing_unsupported_capability', 400, extra);
    if (now.mode === 'limit') return fail('subscription_sharing_usage_limit_exceeded', 429); if (now.mode === 'region') return json({ detail: 'region' }, 403); if (now.mode === 'down') return json({ detail: 'down' }, 503); if (now.mode === 'ineligible') return fail('subscription_sharing_user_not_eligible', 403);
    res.writeHead(200, { 'content-type': 'text/event-stream' }); const say = (type: string, v: object = {}) => res.write(`event: ${type}\ndata: ${JSON.stringify({ type, ...v })}\n\n`); say('response.created');
    const text = now.script || '# 한눈에\n- 시험용 요약입니다. [0]\n', parts = text.match(/[\s\S]{1,7}/g) ?? []; let k = 0;
    for (const delta of parts) { if (res.destroyed) return; if (now.mode === 'cut' && k++ > parts.length / 2) return res.end(); if (now.mode === 'late-limit' && k++ > parts.length / 2) { say('response.failed', { response: { error: { code: 'subscription_sharing_usage_limit_exceeded', message: 'limit' } } }); return res.end(); } say('response.output_text.delta', { delta }); await new Promise((r) => setTimeout(r, now.mode === 'slow' ? 60 : 3)); }
    say('response.completed', { response: { status: 'completed' } }); return res.end();
  }
  json({ error: 'not_found' }, 404);
}).listen(port, '127.0.0.1', () => console.log(`시험용 ChatGPT ${base}`));

import { createServer, type IncomingMessage } from 'node:http';
import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { PGlite } from '@electric-sql/pglite';

/**
 * 시험용 Supabase. 진짜 Postgres(PGlite) 위에서 supabase/schema.sql을 그대로 실행하고,
 * 앱이 쓰는 주소(로그인, rpc, 파일)만 흉내 낸다. 권한 규칙은 실제 역할로 검사한다.
 */
const BEFORE = `
create role anon nologin; create role authenticated nologin;
create schema auth; create table auth.users (id uuid primary key, email text unique);
create function auth.uid() returns uuid language sql stable as $$ select (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;
grant usage on schema auth, public to anon, authenticated;
create schema storage; grant usage on schema storage to anon, authenticated;
create table storage.buckets (id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);
create table storage.objects (id uuid primary key default gen_random_uuid(), bucket_id text references storage.buckets, name text, owner_id text, unique (bucket_id, name));
alter table storage.objects enable row level security;
grant select, insert, update, delete on storage.objects to anon, authenticated;
create function storage.foldername(name text) returns text[] language sql immutable as $$ select (string_to_array(name, '/'))[1:array_length(string_to_array(name, '/'), 1) - 1] $$;
`;
export const SCHEMA = readFileSync(new URL('../../supabase/schema.sql', import.meta.url), 'utf8');

export async function database() {
  const pg = new PGlite();
  await pg.exec(BEFORE);
  await pg.exec(SCHEMA);
  /** 로그인한 사람(또는 로그인하지 않은 사람)의 권한으로 실행한다. */
  const as = <T = Record<string, unknown>>(user: string | null, sql: string, args: unknown[] = []) => pg.transaction(async (tx) => {
    await tx.query(`select set_config('request.jwt.claims', $1, true)`, [user ? JSON.stringify({ sub: user, role: 'authenticated' }) : '']);
    await tx.exec(`set local role ${user ? 'authenticated' : 'anon'}`);
    return (await tx.query<T>(sql, args)).rows;
  });
  const addUser = async (email: string) => { const id = randomUUID(); await pg.query('insert into auth.users values ($1, $2)', [id, email]); return id; };
  const push = async (user: string | null, changes: unknown[]) => (await as<{ r: unknown }>(user, 'select public.push($1::jsonb) as r', [JSON.stringify(changes)]))[0].r as { kind: string; id: string; data: Record<string, unknown>; rev: number }[];
  const pull = async (user: string | null, since = 0, lim = 500) => (await as<{ r: unknown }>(user, 'select public.pull($1, $2) as r', [since, lim]))[0].r as { rows: Awaited<ReturnType<typeof push>>; last: number };
  return { pg, as, addUser, push, pull };
}

const read = async (req: IncomingMessage) => { const parts: Buffer[] = []; for await (const c of req) parts.push(c as Buffer); return Buffer.concat(parts); };
const b64 = (v: object) => Buffer.from(JSON.stringify(v)).toString('base64url');

export async function serve(port: number, accounts: Record<string, string>) {
  const db = await database(), files = new Map<string, Buffer>(), users = new Map<string, string>(), tokens = new Map<string, string>();
  for (const email of Object.keys(accounts)) users.set(email, await db.addUser(email));
  const state = { down: false, old: false, calls: 0 };
  const session = (email: string) => {
    const id = users.get(email)!, exp = Math.floor(Date.now() / 1000) + 3600, access_token = `${b64({ alg: 'HS256', typ: 'JWT' })}.${b64({ sub: id, email, role: 'authenticated', exp })}.${b64({ s: 1 })}`, refresh_token = randomUUID();
    tokens.set(refresh_token, email);
    return { access_token, refresh_token, token_type: 'bearer', expires_in: 3600, expires_at: exp, user: { id, email, aud: 'authenticated', role: 'authenticated', app_metadata: {}, user_metadata: {}, created_at: new Date().toISOString() } };
  };
  const server = createServer(async (req, res) => {
    const url = new URL(req.url!, 'http://x'), path = decodeURIComponent(url.pathname), send = (code: number, body: unknown) => { res.writeHead(code, { 'content-type': 'application/json' }); res.end(JSON.stringify(body)); };
    res.setHeader('access-control-allow-origin', '*'); res.setHeader('access-control-allow-headers', '*, authorization, apikey, content-type, x-client-info, x-upsert, cache-control, prefer, content-profile, accept-profile, x-supabase-api-version'); res.setHeader('access-control-allow-methods', '*');
    if (req.method === 'OPTIONS') { res.writeHead(204); res.end(); return; }
    if (path === '/test/down') { state.down = url.searchParams.get('v') === '1'; send(200, state); return; }
    // 예전 schema.sql만 실행한 서버인 척한다. v=0이면 지금 것을 다시 실행한다.
    if (path === '/test/old') {
      state.old = url.searchParams.get('v') === '1';
      await db.pg.exec(state.old ? `drop function if exists public.kinds(); alter table public.records drop constraint records_kind_check; alter table public.records add constraint records_kind_check check (kind in ('paper', 'file', 'folder', 'mark', 'link', 'pairs', 'anno', 'past'));` : SCHEMA);
      send(200, state); return;
    }
    if (path === '/test/rows') { send(200, (await db.pg.query('select kind, id, data, stamps, rev from public.records order by rev')).rows); return; }
    if (path === '/test/files') { send(200, [...files].map(([k, v]) => [k, v.length])); return; }
    if (state.down) { req.socket.destroy(); return; }
    state.calls++;
    const body = await read(req);
    try {
      if (path === '/auth/v1/token') {
        const b = JSON.parse(body.toString()) as { email?: string; password?: string; refresh_token?: string };
        const email = url.searchParams.get('grant_type') === 'refresh_token' ? tokens.get(b.refresh_token ?? '') : accounts[b.email ?? ''] === b.password ? b.email : undefined;
        if (!email) { send(400, { code: 400, error_code: 'invalid_credentials', msg: 'Invalid login credentials' }); return; }
        // 실제 서버처럼 갱신 표는 한 번만 쓸 수 있다
        if (b.refresh_token) tokens.delete(b.refresh_token);
        send(200, session(email)); return;
      }
      if (path === '/auth/v1/logout') { res.writeHead(204); res.end(); return; }
      const auth = (req.headers.authorization ?? '').replace(/^Bearer /, '').split('.')[1];
      let user: string | null = null;
      try { user = (JSON.parse(Buffer.from(auth ?? '', 'base64url').toString()) as { sub?: string }).sub ?? null; } catch { /* 공개 키로만 부른 경우 */ }
      if (path === '/auth/v1/user') { send(user ? 200 : 401, { id: user }); return; }
      if (path.startsWith('/rest/v1/rpc/')) {
        const b = JSON.parse(body.toString()) as { since?: number; lim?: number; changes?: unknown[] };
        if (path.endsWith('/kinds')) {
          if (state.old) { send(404, { code: 'PGRST202', message: 'Could not find the function public.kinds without parameters in the schema cache' }); return; }
          send(200, (await db.as<{ r: string[] }>(user, 'select public.kinds() as r'))[0].r); return;
        }
        send(200, path.endsWith('/pull') ? await db.pull(user, b.since, b.lim) : await db.push(user, b.changes!)); return;
      }
      const file = path.match(/^\/storage\/v1\/object\/(?:authenticated\/)?papers\/(.+)$/)?.[1];
      if (file && req.method === 'POST') {
        await db.as(user, `insert into storage.objects (bucket_id, name, owner_id) values ('papers', $1, $2)`, [file, user]);
        // supabase-js는 Blob을 form-data로 보낸다. PDF 부분만 꺼낸다.
        const at = body.indexOf('%PDF'), end = /multipart/.test(req.headers['content-type'] ?? '') ? body.lastIndexOf('\r\n--') : body.length;
        files.set(file, body.subarray(at, end)); send(200, { Key: `papers/${file}`, Id: randomUUID() }); return;
      }
      if (file && req.method === 'GET') {
        const [row] = await db.as(user, `select 1 from storage.objects where bucket_id = 'papers' and name = $1`, [file]);
        if (!row) { send(400, { statusCode: '404', error: 'not_found', message: 'Object not found' }); return; }
        res.writeHead(200, { 'content-type': 'application/pdf' }); res.end(files.get(file)); return;
      }
      if (path === '/storage/v1/object/papers' && req.method === 'DELETE') {
        const gone = await db.as<{ name: string }>(user, `delete from storage.objects where bucket_id = 'papers' and name = any($1) returning name`, [(JSON.parse(body.toString()) as { prefixes: string[] }).prefixes]);
        gone.forEach((g) => files.delete(g.name)); send(200, gone); return;
      }
      send(404, { message: `모르는 주소: ${req.method} ${path}` });
    } catch (e) {
      const x = e as { code?: string; message: string };
      if (x.code === '23505') send(400, { statusCode: '409', error: 'Duplicate', message: 'The resource already exists' }); else send(x.code === '42501' ? 403 : 400, { code: x.code, message: x.message });
    }
  });
  await new Promise<void>((ok) => server.listen(port, '127.0.0.1', ok));
  return { server, db, state };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) { const port = Number(process.argv[2] ?? 54321); await serve(port, { 'me@example.test': 'test-password-1', 'other@example.test': 'test-password-2' }); console.log(`시험용 Supabase http://localhost:${port}`); }

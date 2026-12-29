#!/usr/bin/env node
// 가짜 Claude Code. 진짜 계정과 사용량을 쓰지 않고 앱을 시험한다. 놓인 폴더의 mode.json대로 답하고, 받은 것은 asks.jsonl에 남긴다.
import fs from 'node:fs'; import path from 'node:path';
const dir = path.dirname(process.argv[1]), args = process.argv.slice(2), read = (f, or) => { try { return JSON.parse(fs.readFileSync(path.join(dir, f), 'utf8')); } catch { return or; } }, now = { mode: 'ok', script: '한 줄 답입니다. [[1]]', ...read('mode.json', {}) }, wait = (ms) => new Promise((r) => setTimeout(r, ms));
const say = (o) => fs.writeSync(1, JSON.stringify(o) + '\n');
if (args[0] === 'auth') { const on = now.mode !== 'signedout'; say({ loggedIn: on, authMethod: on ? now.auth ?? 'claude.ai' : 'none', apiProvider: 'firstParty' }); process.exit(on ? 0 : 1); }
const input = fs.readFileSync(0, 'utf8'); fs.appendFileSync(path.join(dir, 'asks.jsonl'), JSON.stringify({ args, input, env: Object.keys(process.env), cwd: process.cwd(), pid: process.pid }) + '\n');
const fail = (error, text) => { say({ type: 'assistant', message: { model: '<synthetic>', role: 'assistant', content: [{ type: 'text', text }] }, error }); say({ type: 'result', subtype: 'success', is_error: true, result: text }); process.exit(1); };
say({ type: 'system', subtype: 'init', tools: [], mcp_servers: [], model: 'claude-sonnet-5-6' });
if (now.mode === 'signedout') fail('authentication_failed', 'Not logged in · Please run /login');
if (now.mode === 'limit') fail('rate_limit', "You've hit your session limit · resets 3:45pm");
if (now.mode === 'busy') fail('overloaded', 'API Error: Overloaded');
if (now.mode === 'broken') { process.stderr.write("error: unknown option '--tools'\n"); process.exit(1); }
const parts = now.script.match(/[\s\S]{1,12}/g) ?? []; let k = 0;
for (const text of parts) { if (now.mode === 'cut' && k++ > parts.length / 2) process.exit(1); say({ type: 'stream_event', event: { type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text } } }); await wait(now.mode === 'slow' ? 60 : 2); }
say({ type: 'assistant', message: { model: 'claude-sonnet-5-6', role: 'assistant', content: [{ type: 'text', text: now.script }] } }); say({ type: 'result', subtype: 'success', is_error: false, result: now.script });

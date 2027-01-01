import test from 'node:test';
import assert from 'node:assert/strict';
import { database, SCHEMA } from './server/supabase.ts';
import { diff, fromFields, merge, same, settle, stamps, toFields, type AnnoRecord } from '../src/sync/merge.ts';

const db = await database(), me = await db.addUser('me@example.test'), other = await db.addUser('other@example.test');
const put = (id: string, fields: Record<string, unknown>, at: number, kind = 'paper') => ({ kind, id, fields, at: Object.fromEntries(Object.keys(fields).map((k) => [k, at])) });
const anno = (n: number, session: string, contents: string | null, modifiedAt = '2026-12-28T10:00:00Z'): AnnoRecord => ({ type: 'annotation', key: { k: 1 }, rev: { n, session }, data: contents === null ? null : { contents, color: '#fff', modifiedAt }, resources: {} });

test('서버: 스키마는 두 번 실행해도 된다', async () => { await db.pg.exec(SCHEMA); });

test('서버: 항목마다 나중에 고친 값이 남는다', async () => {
  await db.push(me, [put('p1', { title: 'A', status: 'todo' }, 100)]);
  await db.push(me, [put('p1', { title: 'Mac에서 고침' }, 200)]);
  const [r] = await db.push(me, [put('p1', { title: '더 오래된 변경', status: 'reading' }, 150)]);
  assert.deepEqual(r.data, { title: 'Mac에서 고침', status: 'reading' });
});

test('서버: 마지막으로 받은 뒤의 변경만 빠짐없이 준다', async () => {
  const { last } = await db.pull(me);
  await Promise.all([db.push(me, [put('p2', { title: '가' }, 1)]), db.push(me, [put('p3', { title: '나' }, 1), put('p4', { title: '다' }, 1)])]);
  const a = await db.pull(me, last, 2), b = await db.pull(me, a.last, 2);
  assert.deepEqual([...a.rows, ...b.rows].map((r) => r.id).sort(), ['p2', 'p3', 'p4']);
  assert.equal((await db.pull(me, b.last)).rows.length, 0);
  // 같은 값을 다시 보내면 차례가 늘지 않는다
  await db.push(me, [put('p2', { title: '가' }, 5)]);
  assert.equal((await db.pull(me, b.last)).rows.length, 0);
});

test('서버: 요약과 대화와 부탁을 받고, 무엇을 받는지 알려 준다', async () => {
  const kinds = (await db.as<{ r: string[] }>(me, 'select public.kinds() as r'))[0].r;
  assert.ok(['paper', 'summary', 'talk', 'ask'].every((k) => kinds.includes(k)));
  const at = { kind: 'summary', id: 'p1' };
  await db.push(me, [{ ...at, fields: { 'line:a': { text: 'AI' }, 'line:b': { text: 'AI' } }, at: { 'line:a': 100, 'line:b': 100 } }]);
  // 두 기기에서 서로 다른 줄을 고치면 둘 다 남는다
  await db.push(me, [{ ...at, fields: { 'line:a': { text: 'iPad에서' } }, at: { 'line:a': 200 } }]);
  const [r] = await db.push(me, [{ ...at, fields: { 'line:b': { text: 'Mac에서' } }, at: { 'line:b': 150 } }]);
  assert.deepEqual(r.data, { 'line:a': { text: 'iPad에서' }, 'line:b': { text: 'Mac에서' } });
  assert.equal((await db.pull(other)).rows.length, 0);
  await assert.rejects(db.push(me, [put('x', { a: 1 }, 1, 'unknown')]), /records_kind_check/);
  await assert.rejects(db.as(null, 'select public.kinds()'), /permission denied/);
});

test('서버: 다른 계정과 로그인하지 않은 사람은 볼 수도 바꿀 수도 없다', async () => {
  assert.equal((await db.pull(other)).rows.length, 0);
  await db.push(other, [put('p1', { title: '남의 것' }, 999)]);
  assert.equal((await db.pull(me)).rows.find((r) => r.id === 'p1')!.data.title, 'Mac에서 고침');
  await assert.rejects(db.pull(null), /permission denied/);
  await assert.rejects(db.push(null, []), /permission denied/);
  await assert.rejects(db.as(null, 'select * from public.records'), /permission denied/);
  await assert.rejects(db.as(other, 'insert into public.records (user_id, kind, id, data, rev) values ($1, $2, $3, $4, 1)', [me, 'paper', 'x', '{}']), /row-level security/);
  assert.equal((await db.as(other, 'select * from public.records where user_id = $1', [me])).length, 0);
});

test('서버: PDF는 자기 폴더에만 넣고 읽는다', async () => {
  const add = (who: string | null, name: string) => db.as(who, `insert into storage.objects (bucket_id, name) values ('papers', $1)`, [name]);
  await add(me, `${me}/a.pdf`);
  await assert.rejects(add(other, `${me}/b.pdf`), /row-level security/);
  await assert.rejects(add(null, `${me}/c.pdf`), /row-level security/);
  assert.equal((await db.as(other, 'select * from storage.objects')).length, 0);
  assert.equal((await db.as(null, 'select * from storage.objects')).length, 0);
  await db.as(other, 'delete from storage.objects');
  assert.equal((await db.as(me, 'select * from storage.objects')).length, 1);
});

test('서버: 주석은 판 번호가 높은 쪽만 남는다', async () => {
  const send = (r: AnnoRecord) => db.push(me, [{ kind: 'anno', id: 'f:k', record: { base: {}, record: r, resources: {} } }]);
  const text = (r: Awaited<ReturnType<typeof send>>) => ((r[0].data.record as AnnoRecord).data as { contents: string } | null)?.contents;
  await send(anno(2, 'a', '둘'));
  assert.equal(text(await send(anno(1, 'z', '하나'))), '둘');
  assert.equal(text(await send(anno(2, 'b', '같은 판, 큰 이름'))), '같은 판, 큰 이름');
  assert.equal(text(await send(anno(10, 'a', '열'))), '열');
});

test('서버: 이 기기에만 보관하면 내용이 지워지고, 오래된 변경이 되살리지 못한다', async () => {
  await db.push(me, [put('secret', { title: '심사 중인 원고' }, 100)]);
  const [r] = await db.push(me, [{ kind: 'paper', id: 'secret', forget: 500 }]);
  assert.deepEqual(r.data, { gone: 500 });
  assert.deepEqual((await db.push(me, [put('secret', { title: '늦게 온 변경' }, 400)]))[0].data, { gone: 500 });
  assert.deepEqual((await db.push(me, [put('secret', { title: '다시 맞춤' }, 600)]))[0].data, { title: '다시 맞춤' });
  assert.deepEqual(await db.push(me, [{ kind: 'paper', id: 'never', forget: 1 }]), []);
});

test('기기: 바뀐 항목만 보내고, 받는 동안 고친 것은 지키며 합친다', () => {
  const base = { title: 'A', folderIds: ['x'], updatedAt: 1 }, local = { title: 'A', folderIds: ['x', 'y'], updatedAt: 9 };
  assert.deepEqual(diff(local, base), { folderIds: ['x', 'y'], updatedAt: 9 });
  assert.equal(diff({ ...base, updatedAt: 50 }, base), null);
  assert.deepEqual(merge(local, base, { title: 'B', folderIds: ['x'], updatedAt: 5 }), { title: 'B', folderIds: ['x', 'y'], updatedAt: 9 });
  // 실행 취소로 사라진 값은 null로 보낸다
  assert.deepEqual(diff({ title: 'A' }, { title: 'A', deletedAt: 3 }), { deletedAt: null });
  assert.ok(same({ a: null }, {}));
});

test('기기: 읽던 쪽은 기기마다 따로 보낸다', () => {
  const p = { id: 'p', title: 'T', page: { en: 3, ko: 0 }, places: { mac: { page: 3, at: 70 } }, updatedAt: 5 }, f = toFields('paper', p);
  assert.deepEqual(f, { title: 'T', updatedAt: 5, 'place:mac': { page: 3, at: 70 } });
  assert.deepEqual(stamps(f, 99), { title: 5, updatedAt: 5, 'place:mac': 70 });
  const got = fromFields('paper', 'p', { ...f, 'place:ipad': { page: 7, at: 80 } }, p);
  assert.deepEqual(got.page, { en: 3, ko: 0 });
  assert.deepEqual(Object.keys(got.places as object), ['mac', 'ipad']);
});

test('기기: 같은 메모를 양쪽에서 고치면 나중 것이 남고 밀려난 것을 돌려준다', () => {
  const base = anno(1, 'a', '처음'), early = anno(3, 'mac', 'Mac에서', '2026-12-28T10:00:00Z'), late = anno(2, 'pad', 'iPad에서', '2026-12-28T11:00:00Z');
  for (const [l, s] of [[early, late], [late, early]]) {
    const r = settle(l, base, s);
    assert.equal(r.record.data!.contents, 'iPad에서'); assert.equal(r.lost, 'Mac에서'); assert.equal(r.record.rev.n, 4); assert.ok(r.clash);
  }
});

test('기기: 한쪽이 지우고 한쪽이 고치면 고친 쪽을 살린다', () => {
  const base = anno(1, 'a', '처음'), gone = anno(2, 'z', null), edited = anno(2, 'b', '고침');
  assert.equal(settle(gone, base, edited).record.data!.contents, '고침');
  assert.equal(settle(edited, base, gone).record.data!.contents, '고침');
  // 한쪽만 지웠으면 지운 것이 맞다
  assert.equal(settle(base, base, gone).record.data, null);
  assert.equal(settle(gone, base, base).record.data, null);
});

test('기기: 보내는 동안 고친 메모는 충돌이 아니다', () => {
  // 서버가 방금 보낸 1판을 돌려줬고, 그 사이 이 기기는 2판을 만들었다
  const sent = anno(1, 'mac', '처음'), now = anno(2, 'mac', '이어서 고침');
  assert.deepEqual(settle(now, sent, sent), { record: now, clash: false });
});

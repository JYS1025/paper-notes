-- 논문 노트 동기화. Supabase의 SQL Editor에 전체를 붙여 넣고 한 번 실행한다. 다시 실행해도 자료는 그대로다.

-- 기록 하나가 한 줄이다. 논문, 폴더, 표시, 주석처럼 종류가 달라도 같은 방식으로 맞춘다.
create table if not exists public.records (
  user_id    uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  kind       text        not null check (kind in ('paper', 'file', 'folder', 'mark', 'link', 'pairs', 'anno', 'past', 'summary', 'talk', 'ask')),
  id         text        not null check (length(id) between 1 and 400),
  data       jsonb       not null,
  stamps     jsonb       not null default '{}',   -- 항목마다 고친 시각(ms). '*'는 그보다 오래된 변경을 받지 않는 선이다.
  rev        bigint      not null,                -- 서버가 매기는 차례. 기기는 마지막으로 받은 차례 뒤만 받아 간다.
  updated_at timestamptz not null default now(),
  primary key (user_id, kind, id)
);
-- 예전에 만든 표도 AI 요약(summary), 대화(talk), iPad가 Mac에 하는 부탁(ask)을 받게 한다.
alter table public.records drop constraint if exists records_kind_check;
alter table public.records add constraint records_kind_check check (kind in ('paper', 'file', 'folder', 'mark', 'link', 'pairs', 'anno', 'past', 'summary', 'talk', 'ask'));
create index if not exists records_by_rev on public.records (user_id, rev);
create sequence if not exists public.records_rev;

-- 로그인한 사람은 자기 기록만 읽고 쓴다. 로그인하지 않으면 아무것도 보이지 않는다.
alter table public.records enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'records' and policyname = 'own records') then
    create policy "own records" on public.records for all to authenticated
      using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
  end if;
end $$;
revoke all on public.records from anon, public;
revoke all on sequence public.records_rev from anon, public;
grant select, insert, update on public.records to authenticated;
grant usage on sequence public.records_rev to authenticated;

-- 이 서버가 받는 종류. 앱은 이것을 보고 AI 요약과 대화를 보낼지 정한다.
create or replace function public.kinds()
returns text[] language sql immutable set search_path = '' as $$ select array['paper', 'file', 'folder', 'mark', 'link', 'pairs', 'anno', 'past', 'summary', 'talk', 'ask'] $$;

-- 받기: since 뒤에 바뀐 기록을 차례대로 준다.
create or replace function public.pull(since bigint, lim int default 500)
returns jsonb language sql stable security invoker set search_path = '' as $$
  with page as (
    select r.kind, r.id, r.data, r.rev from public.records r
    where r.user_id = (select auth.uid()) and r.rev > since
    order by r.rev limit least(greatest(lim, 1), 1000)
  )
  select jsonb_build_object(
    'rows', coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'id', id, 'data', data, 'rev', rev) order by rev), '[]'),
    'last', coalesce(max(rev), since)
  ) from page;
$$;

-- 보내기: 항목마다 나중에 고친 값을 남기고, 합친 결과를 돌려준다.
--   { kind, id, fields: {항목: 값}, at: {항목: 시각} }   보통 기록
--   { kind: 'anno', id, record: {...} }                  PDF 주석. 엔진이 매긴 판 번호가 높은 쪽을 남긴다.
--   { kind, id, forget: 시각 }                           '이 기기에만 보관'. 서버에서 내용을 지운다.
create or replace function public.push(changes jsonb)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  me     uuid := (select auth.uid());
  c      jsonb;
  f      text;
  v      jsonb;
  cur    public.records;
  d      jsonb;
  s      jsonb;
  t      bigint;
  floor_ bigint;
  dirty  boolean;
  a      jsonb;
  b      jsonb;
  out_   jsonb := '[]';
begin
  if me is null then raise exception 'sign in first' using errcode = '42501'; end if;
  if jsonb_typeof(changes) is distinct from 'array' or jsonb_array_length(changes) > 1000 then
    raise exception 'changes must be a list of at most 1000' using errcode = '22023';
  end if;
  -- 두 기기가 동시에 보내도 차례대로 처리한다. 차례 번호와 저장 순서가 같아야 받기에서 빠지는 것이 없다.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(me::text, 0));

  for c in select value from jsonb_array_elements(changes) loop
    select * into cur from public.records r where r.user_id = me and r.kind = c ->> 'kind' and r.id = c ->> 'id';
    d := coalesce(cur.data, '{}'); s := coalesce(cur.stamps, '{}'); dirty := false;

    if c ? 'forget' then
      if cur.id is not null then
        t := (c ->> 'forget')::bigint;
        d := jsonb_build_object('gone', t); s := jsonb_build_object('*', t); dirty := true;
      end if;

    elsif c ->> 'kind' = 'anno' then
      a := c -> 'record' -> 'record' -> 'rev'; b := d -> 'record' -> 'rev';
      if a is null then raise exception 'anno without rev' using errcode = '22023'; end if;
      if b is null or (a ->> 'n')::bigint > (b ->> 'n')::bigint
         or ((a ->> 'n')::bigint = (b ->> 'n')::bigint and (a ->> 'session') collate "C" > (b ->> 'session') collate "C") then
        d := c -> 'record'; dirty := true;
      end if;

    else
      floor_ := coalesce((s ->> '*')::bigint, 0);
      for f, v in select key, value from jsonb_each(c -> 'fields') loop
        t := coalesce((c -> 'at' ->> f)::bigint, 0);
        if t >= greatest(coalesce((s ->> f)::bigint, 0), floor_) and (d -> f) is distinct from v then
          d := (d - 'gone') || jsonb_build_object(f, v); s := s || jsonb_build_object(f, t); dirty := true;
        end if;
      end loop;
    end if;

    if dirty then
      insert into public.records as r (user_id, kind, id, data, stamps, rev, updated_at)
      values (me, c ->> 'kind', c ->> 'id', d, s, nextval('public.records_rev'), now())
      on conflict (user_id, kind, id) do update
        set data = excluded.data, stamps = excluded.stamps, rev = excluded.rev, updated_at = excluded.updated_at
      returning * into cur;
    end if;
    if cur.id is not null then
      out_ := out_ || jsonb_build_array(jsonb_build_object('kind', cur.kind, 'id', cur.id, 'data', cur.data, 'rev', cur.rev));
    end if;
  end loop;
  return out_;
end $$;

revoke execute on function public.kinds(), public.pull(bigint, int), public.push(jsonb) from public, anon;
grant execute on function public.kinds(), public.pull(bigint, int), public.push(jsonb) to authenticated;

-- PDF 보관함. 공개하지 않고, 파일 이름은 "사용자 번호/파일 해시.pdf"다.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('papers', 'papers', false, 52428800, array['application/pdf'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

do $$ begin
  if not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'papers: read own') then
    create policy "papers: read own" on storage.objects for select to authenticated
      using (bucket_id = 'papers' and (storage.foldername(name))[1] = (select auth.uid())::text);
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'papers: add own') then
    create policy "papers: add own" on storage.objects for insert to authenticated
      with check (bucket_id = 'papers' and (storage.foldername(name))[1] = (select auth.uid())::text);
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'papers: remove own') then
    create policy "papers: remove own" on storage.objects for delete to authenticated
      using (bucket_id = 'papers' and (storage.foldername(name))[1] = (select auth.uid())::text);
  end if;
end $$;

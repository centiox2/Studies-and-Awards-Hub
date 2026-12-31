-- The student a payment is for, chosen when it's added (their id in the
-- student tracker, and their name as it was then). Empty: not chosen; the
-- app then still finds payments by the payer's name.
alter table public.revenue_entries add column if not exists student_id text;
alter table public.revenue_entries add column if not exists student_name text;

-- As before, but a column the sender doesn't know keeps what it has.
create or replace function private.upsert_rows(p_table text, p_pk text, p_rows jsonb)
returns void language plpgsql security definer set search_path = '' set timezone = 'Africa/Nairobi' as $$
declare
  sets text;
  newer text := '';
  clock_limit timestamptz := now() + interval '5 minutes';
  stamp text;
begin
  if p_rows is null or jsonb_array_length(p_rows) = 0 then return; end if;
  foreach stamp in array array['updated_at', 'changed_at', 'imported_at'] loop
    select jsonb_agg(case
      when case when pg_input_is_valid(v->>stamp, 'timestamp with time zone')
        then (v->>stamp)::timestamptz > clock_limit else false end
      then jsonb_set(v, array[stamp], to_jsonb(to_char(clock_limit, 'YYYY-MM-DD"T"HH24:MI:SS.US')))
      else v end)
    into p_rows from jsonb_array_elements(p_rows) v;
  end loop;
  if p_table in ('count_changes', 'application_changes', 'revenue_changes') then
    execute format(
      'insert into public.%I select * from jsonb_populate_recordset(null::public.%I, $1) '
      'on conflict (%I) do nothing', p_table, p_table, p_pk) using p_rows;
    return;
  end if;
  select string_agg(format('%I = excluded.%I', column_name, column_name), ', ')
    into sets
    from information_schema.columns
    where table_schema = 'public' and table_name = p_table
      and column_name <> p_pk
      -- Only what the app sent: one from before a column was added doesn't
      -- know of it, and mustn't empty it.
      and exists (select 1 from jsonb_array_elements(p_rows) r where r ? column_name);
  if sets is null then return; end if;
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = p_table
               and column_name = 'updated_at') then
    newer := ' where case when pg_input_is_valid(excluded.updated_at, ''timestamp with time zone'') then '
      'not pg_input_is_valid(t.updated_at, ''timestamp with time zone'') or '
      'case when pg_input_is_valid(t.updated_at, ''timestamp with time zone'') then '
      'excluded.updated_at::timestamptz >= t.updated_at::timestamptz '
      'or t.updated_at::timestamptz > now() + interval ''5 minutes'' end else false end';
  end if;
  execute format(
    'insert into public.%I as t select * from jsonb_populate_recordset(null::public.%I, $1) '
    'on conflict (%I) do update set %s%s',
    p_table, p_table, p_pk, sets, newer) using p_rows;
end $$;

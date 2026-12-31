-- 3.49: message templates: words kept to send again, to a client (WhatsApp,
-- email) or in a chat. What's in square brackets is filled in by the app
-- ([first name]) or by whoever sends it ([day]).
--
-- Everyone keeps their own, 100 at most. Admins and department heads also
-- keep the office's, which everyone may use; an admin may change any of
-- those. Safe to run again.

create table if not exists private.message_templates (
  id bigint generated always as identity primary key,
  -- Null: made with the app, or by someone whose account is gone.
  owner_id bigint references private.app_users (id) on delete set null,
  name text not null check (length(name) between 1 and 60),
  body text not null check (length(body) between 1 and 1000),
  office boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists message_templates_owner on private.message_templates (owner_id);
alter table private.message_templates enable row level security;
revoke all on private.message_templates from public, anon, authenticated;

-- To begin with: four for the office, when there are none at all.
insert into private.message_templates (name, body, office)
select v.name, v.body, true
  from (values
    ('Documents we still need',
     E'Hello [first name],\n\nTo go on with your application we still need:\n[the documents]\n\nPlease send them by [day]. A clear photo or a PDF is fine.\n\nThank you,\n[my name]\nStudies and Awards'),
    ('We have your documents',
     E'Hello [first name],\n\nThank you, we have your documents. We are checking them and will tell you by [day] if anything is missing.\n\n[my name]\nStudies and Awards'),
    ('Visa approved',
     E'Hello [first name],\n\nGood news: your visa has been approved. Congratulations!\n\nPlease come to the office on [day], so we can go through your travel plans together.\n\n[my name]\nStudies and Awards'),
    ('Fee reminder',
     E'Hello [first name],\n\nA reminder that your payment of [amount] is due on [day]. If you have paid already, please send us the receipt.\n\nThank you,\n[my name]\nStudies and Awards')
  ) v (name, body)
 where not exists (select 1 from private.message_templates);

-- What [p_me] may use, by name, and whether they may keep the office's.
create or replace function private.message_templates_json(p_me bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'may_share', private.template_is_admin(p_me) or private.template_is_head(p_me),
    'templates', coalesce((
      select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'body', t.body, 'office', t.office,
          'may_edit', t.owner_id is not distinct from p_me or private.template_is_admin(p_me))
          order by lower(t.name), t.id)
        from private.message_templates t
       where t.owner_id = p_me or t.office), '[]'::jsonb));
$$;

create or replace function public.message_templates(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  return private.message_templates_json(private.token_user(p_token));
end $$;

-- The one to change or delete, held; refused unless it's theirs, or the
-- office's and they're an admin.
create or replace function private.message_template_held(p_me bigint, p_id bigint)
returns private.message_templates language plpgsql security definer set search_path = '' as $$
declare t private.message_templates;
begin
  select * into t from private.message_templates where id = p_id for update;
  if t.id is null or not (t.owner_id is not distinct from p_me or t.office) then
    raise exception 'unknown_template' using errcode = '22023';
  end if;
  if t.owner_id is distinct from p_me and not private.template_is_admin(p_me) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return t;
end $$;

-- Adds one (no id) or changes it; the whole list back.
create or replace function public.message_template_save(p_token text, p_id bigint, p_name text, p_body text, p_office boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_name text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
  v_body text := btrim(replace(coalesce(p_body, ''), E'\r', ''), E' \n\t');
  v_office boolean := coalesce(p_office, false);
  old private.message_templates;
begin
  if v_name = '' then
    raise exception 'template_name_required' using errcode = '22023';
  end if;
  if length(v_name) > 60 then
    raise exception 'template_name_too_long' using errcode = '22023';
  end if;
  if v_body = '' then
    raise exception 'template_words_required' using errcode = '22023';
  end if;
  if length(v_body) > 1000 then
    raise exception 'template_too_long' using errcode = '22023';
  end if;
  -- One save at a time for each person, so the count holds.
  perform 1 from private.app_users where id = me for update;
  if p_id is not null then
    old := private.message_template_held(me, p_id);
  elsif (select count(*) from private.message_templates where owner_id = me) >= 100 then
    raise exception 'too_many_templates' using errcode = '22023';
  end if;
  -- (Someone no longer a head may still change the words of theirs.)
  if v_office and not coalesce(old.office, false)
     and not (private.template_is_admin(me) or private.template_is_head(me)) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if p_id is null then
    insert into private.message_templates (owner_id, name, body, office) values (me, v_name, v_body, v_office);
  else
    update private.message_templates
       set name = v_name, body = v_body, office = v_office, updated_at = now(),
           -- Made with the app and now only for oneself: it's theirs.
           owner_id = case when v_office then owner_id else coalesce(owner_id, me) end
     where id = p_id;
  end if;
  return private.message_templates_json(me);
end $$;

create or replace function public.message_template_delete(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  perform private.message_template_held(me, p_id);
  delete from private.message_templates where id = p_id;
  return private.message_templates_json(me);
end $$;

-- The activity log notes the ones added, changed and deleted.
drop trigger if exists audit_row on private.message_templates;
create trigger audit_row after insert or update or delete on private.message_templates
  for each row execute function private.audit_row();

do $do$
declare f text;
begin
  foreach f in array array['private.message_templates_json(bigint)', 'private.message_template_held(bigint,bigint)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
  foreach f in array array['public.message_templates(text)', 'public.message_template_save(text,bigint,text,text,boolean)',
      'public.message_template_delete(text,bigint)'] loop
    execute format('revoke all on function %s from public', f);
    execute format('grant execute on function %s to anon, authenticated', f);
  end loop;
end $do$;

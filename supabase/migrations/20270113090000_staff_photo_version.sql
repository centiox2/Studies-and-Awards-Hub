-- A staff photo's version starts from the time it was added, not from 1.
--
-- Devices keep a photo under its version. Removing one and adding another
-- began again at 1, so a device that still had the first one's "1" went on
-- showing the removed photo. Photos already there keep their version.
create or replace function public.staff_photo_set(p_token text, p_user bigint, p_photo text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.staff_editor(p_token, p_user);
  v_bytes bytea;
  v_len int;
  v_version int;
begin
  if p_photo is null or btrim(p_photo) = '' then
    delete from private.staff_photos where user_id = p_user;
    return jsonb_build_object('version', null);
  end if;
  -- 64 KB is about 87,400 base64 characters: refuse more before decoding.
  if length(p_photo) > 90000 then
    raise exception 'photo_too_big' using errcode = '22023';
  end if;
  begin
    v_bytes := decode(p_photo, 'base64');
  exception when others then
    raise exception 'bad_photo' using errcode = '22023';
  end;
  v_len := octet_length(v_bytes);
  if v_len > 65536 then
    raise exception 'photo_too_big' using errcode = '22023';
  end if;
  -- A whole JPEG: starts FF D8 FF, ends FF D9.
  if v_len < 100
     or substring(v_bytes from 1 for 3) <> '\xffd8ff'::bytea
     or substring(v_bytes from v_len - 1 for 2) <> '\xffd9'::bytea then
    raise exception 'bad_photo' using errcode = '22023';
  end if;
  insert into private.staff_photos (user_id, photo, version, updated_by, updated_at)
  values (p_user, v_bytes, extract(epoch from clock_timestamp())::int, me, now())
  on conflict (user_id) do update
    set photo = excluded.photo,
        version = greatest(private.staff_photos.version + 1, excluded.version),
        updated_by = excluded.updated_by, updated_at = now()
  returning version into v_version;
  return jsonb_build_object('version', v_version);
end $$;

revoke all on function public.staff_photo_set(text, bigint, text) from public;
grant execute on function public.staff_photo_set(text, bigint, text) to anon, authenticated;

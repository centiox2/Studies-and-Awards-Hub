# Where files are kept

Photos, voice messages, files on tasks and forms are sent to the online
database, which checks and saves them. When a file storage is set up, a job
(`supabase/functions/file-store`, woken every five minutes) takes those over
2 KB out: each is locked with a key of its own (AES-256), copied to a private
bucket, read back, and only then does the database let its own copy go. The
storage never sees what's in a file. Until it's set up, or while it can't be
reached, files stay in the database and everything works.

The app opens a stored file with a link the database signs for 15 minutes,
after the same checks as always (`lib/services/stored_file.dart`).

Files no message, task or form has any more are deleted from the bucket
after 30 days.

## Setting up a place

Any storage that speaks S3 works: Backblaze B2, Cloudflare R2, Amazon S3, or
a server of your own with a program such as Versity S3 Gateway (free, keeps
the files in an ordinary folder; the checks try the job on it) or Garage. It must be reachable over https by the
online database's functions and by every phone and computer.

1. Make a **private** bucket. Set it to keep only the last version of a file.
   For the web app, allow downloads (GET) from other sites (CORS).
2. Make a key that can read, write and delete in that bucket only.
3. In Supabase, Vault, add `files_<name>_key_id` and `files_<name>_key`,
   where `<name>` is a short name for the place (`backblaze`). Add
   `file_store_url`: `https://<project>.supabase.co/functions/v1/file-store`.
4. Deploy the `file-store` function without JWT checks (it checks a token of
   its own).
5. For the web app, put the place's `https://<host>` in `connect-src` in
   `vercel.json` (Backblaze's EU region is there already).
6. In the SQL editor:

```sql
insert into private.file_places (name, host, region, bucket)
  values ('backblaze', 's3.<region>.backblazeb2.com', '<region>', '<bucket>');
update private.file_store_config set place = 'backblaze', on_now = true;
```

| | host | region |
| --- | --- | --- |
| Backblaze B2 | `s3.<region>.backblazeb2.com` | as in the host |
| Cloudflare R2 | `<account>.r2.cloudflarestorage.com` | `auto` |
| Amazon S3 | `s3.<region>.amazonaws.com` | as in the host |
| Your own server | its address, with `:port` if it isn't 443 | as set there, often `us-east-1` |

Settings, Data, Room for chat files says how much is stored and whether the
job has trouble.

## Moving to another place

Set the new place up as above and make it the one in use:

```sql
update private.file_store_config set place = 'office';
```

New files go there, and the job copies the others over, about 20 every five
minutes. Meanwhile each opens from where it is. This says how many are left:

```sql
select place, count(*) from private.stored_files where stored_at is not null group by place;
```

Nothing is deleted at the old place. When none are left there, delete its
bucket and its key.

## Moving the whole online database

It's Postgres with Supabase, which is open source and also runs on a server
of your own. To move: restore the nightly copy there, deploy the functions
in `supabase/functions`, set their secrets, and build the app with the new
address (`SUPABASE_URL` and `SUPABASE_KEY`, see `lib/config/cloud_config.dart`). The files needn't move.

`inbox_key` in Vault opens the Inbox's messages and every stored file:
**without it they can't be read again**. It's in the locked nightly copy
(`inbox-key.csv`): put it in the new Vault before anyone signs in. The other
secrets aren't in the copy and are made again.

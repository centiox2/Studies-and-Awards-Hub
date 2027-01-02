# Safer sign-in

The server decides everything here; the app only asks and shows. Nothing is
on after the update: each rule starts when an admin switches it on.

## What there is

| | Where |
|---|---|
| **Two-step sign-in** for admins: a six-digit code from any authenticator app, at a new sign-in and once a week | Settings › You |
| **Recovery codes**: ten, each works once, shown once | the same place |
| **A sign-in belongs to one device**: copied somewhere else, it's ended and the person is told | always, from the first sign-in with this version |
| **The password again** before what can't easily be undone (ten minutes' peace after it) | asked when needed |
| **New devices wait for an admin** | Settings › People › Rules for signing in |
| **Only at office hours** (staff; Nairobi time) | the same |
| **Only new enough versions** | the same |
| Passwords seen in a leak are refused | since before; `passwordLeaked` |

## How it works

The app sends two headers with every call: `x-sahub-device`, a random key made
on the device and kept where the sign-in is kept, and `x-sahub-version`. The
server keeps only a hash of the key. Every function that takes a sign-in goes
through `private.token_user` / `token_role`, and they go through
`private.pass_gate`, which answers with one of:

| Code | The app shows |
|---|---|
| `code_needed` | this week's code |
| `code_setup_needed` | setting up an authenticator |
| `update_needed` | the update button |
| `outside_hours` | a message, and Try again |

`SignInGateCover` lies over the whole app while one of these stands. What's
open under it stays, edits wait on the device, and nobody is signed out.
`confirm_needed` is different: only the functions named in
`private.confirm_actions` say it, and the app asks for the password in a
window and calls once more (`CloudSyncController.callAsUser`).

The edge functions (`google-drive`, `link-preview`) pass the header on. A
server call without it, made with the service key, is let through.

Signing in: `user_sign_in`. It says `code_needed`, `approval_needed` or
`device_refused` only after the password was right. On a server without this
update the app goes back to `user_login` by itself.

## It can't lock the office out

- The rule "admins need an authenticator" and "an admin lets new devices in"
  need the admin who switches them on to have an authenticator.
- The oldest version allowed can't be newer than the one being used.
- Admins are not held to the hours, and give a code instead of waiting for
  another admin.
- A lost phone: a recovery code, or another admin presses Reset. With only one
  admin and no codes left, the owner of the Supabase project can empty the
  rule: `update private.sign_in_rules set admins_need_code = false`, and
  delete that admin's row in `private.user_codes`.

## What it doesn't do

- Someone who controls the computer itself can read what the app reads. The
  device key stops a copied sign-in, not a taken-over PC.
- The version a device says it has is its own word: the rule keeps old
  versions off, not someone who means harm.
- Without internet, the cover can't be asked for, so what's already on the
  device can be read. Nothing is sent or fetched then.

Tests: `tool/safer_sign_in_sql_test.mjs`, `test/safer_sign_in_test.dart`.

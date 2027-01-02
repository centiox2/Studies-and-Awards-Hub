# Notifications on Windows and Android

## What works without any setup

- **Windows**: notifications keep coming with S&A Hub closed, from a small
  program beside it ([windows-agent.md](windows-agent.md)). It needs "Remember
  me" at sign-in. Without it, closing the window leaves the app in the tray (by
  the clock). Both start with Windows; the switches are in Settings ›
  Notifications. Right-click the tray icon to quit.
- **Android**: with the app closed, a background check runs about every
  15 minutes (Android decides exactly when) for the account kept signed in
  ("Remember me"). To-dos with a time are handed to Android, which shows
  them when the time comes.

Outside the app a title starts with the part of the app it is from ("Inbox: …",
"Tasks: …"): `ReportNotification.place` in the app, `placeOf` in
`supabase/functions/push-sender/send.ts`. The two have to say the same.

Which kinds pop up is the online database's to say
(`private.notification_kinds.pops_up`); the rest wait under the bell. Messages
on a task pop up for everyone on it. Each task shows how many of its
notifications weren't opened (`report_badge`'s `tasks`, `TaskNews` in the app);
opening the task, or reading its conversation, marks them read
(`report_task_opened`, `notify_talk_read`).

## Instant notifications on Android (Firebase)

Optional. Until it's set up, phones keep the 15-minute check. Once it
works, a task given to you or returned, or an @mention, arrives within
seconds, and the 15-minute check switches itself off.

1. In the [Firebase console](https://console.firebase.google.com), create a
   project (Google Analytics isn't needed).
2. Add an **Android app** with the package name
   `com.clienttracker.client_tracker`. You can skip downloading
   `google-services.json`: the app is given the same details when it's
   built.
3. From Project settings › General › Your apps, copy these into GitHub
   (repository Settings › Secrets and variables › Actions › New repository
   secret):

   | GitHub secret         | Firebase field          |
   | --------------------- | ----------------------- |
   | `FIREBASE_API_KEY`    | Web API key             |
   | `FIREBASE_APP_ID`     | App ID (`1:…:android:…`)|
   | `FIREBASE_PROJECT_ID` | Project ID              |
   | `FIREBASE_SENDER_ID`  | Project number          |

4. Project settings › Service accounts › **Generate new private key**. Open
   the downloaded JSON file and paste its whole contents into Supabase:
   Dashboard › Edge Functions › Secrets › add `FIREBASE_SERVICE_ACCOUNT`.
   Keep the file private and delete it afterwards; don't commit it or
   send it to anyone.
5. Release a new version (the Android build picks up the secrets). Phones
   register when they next open the app.

The database side is already in place: `push_devices` (each phone, tied to
the sign-in it registered with, so signing out removes it), a trigger that
wakes the `push-sender` edge function when a notification is added, and
Vault entries `push_sender_url` and `push_job_token`.

To check it's working: Supabase › SQL editor,
`select ready, checked_at from private.push_config;` shows `ready = true`
after the first notification is sent.

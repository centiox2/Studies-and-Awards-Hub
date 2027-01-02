# S&A Hub

> **Finding your way around the code:** see [docs/CODEMAP.md](docs/CODEMAP.md), a map of every source file, page, online function, test and workflow (regenerate it with `dart run tool/codemap.dart`).

*Formerly Client Tracker.* The operations app of Studies and Awards Limited: client numbers, revenue, applications, and everyone's daily reports.

A cross-platform **weekly client tracking** app built with **Flutter** — designed to replace the weekly Excel spreadsheet used to record how many **New** and **Existing** clients each staff member handles per day.

Initially targets **Windows desktop**; the same codebase compiles for **Android and iOS** (both platforms are already configured) with a responsive UI (sidebar on desktop, bottom navigation + one-day-at-a-time view on phones).

---

## The workflow it replaces

Instead of rebuilding a spreadsheet every week:

1. Open the app → **New Week**.
2. The app computes the Monday–Friday dates and shows them for confirmation.
3. All **currently active staff** are added to all five days automatically.
4. Enter numbers during the day — **totals update instantly**, everything **saves automatically**.
5. Past weeks stay in **History**, still editable, still exportable.

Values are **cumulative per day**: if Ellis has `New = 3` at 10 AM and you type `5` at 1 PM, the stored value is **5** (the current tally), not 8.

## Main screens

| Screen | What it does |
| --- | --- |
| **Dashboard** | Today's totals, this week's New / Existing / Total / Daily Average, staff count, quick actions (Open this week, New week), a by-day stacked bar chart and "Go to" shortcuts. |
| **Weekly Tracker** | Desktop: entire Monday–Friday grid at once (staff rows × day columns of New/Existing, weekly summary per staff). Mobile: one day at a time with a segmented day switcher. Enter moves to the next field. |
| **History** | All weeks with their totals, search, tap to reopen (editable), delete with confirmation. |
| **Staff Management** | Add, rename, deactivate, reactivate, delete (with confirmation), reorder by dragging. Deactivated staff keep all historical numbers and are excluded from new weeks only. |
| **Settings** | Light/Dark/System theme, **Export week → .xlsx**, **Backup / Restore** (portable JSON). |

## Design system — "Clarity"

Calm, light-first and data-focused: white cards on a soft grey page, with the Studies and Awards **navy** (`Dt.brandNavy`, `#001A45`) as the one accent and the logo's **gold** (`Dt.brandGold`, `#FBBA00`) taking its place in dark mode. All tokens live in `lib/design/app_theme.dart` (`Dt` for sizes and fixed colours, `Clarity` for the light and dark palettes); shared building blocks (cards, KPI tiles, pills, meters, page headers) live in `lib/widgets/clarity.dart` and `lib/widgets/app_page_header.dart`. No screen hardcodes colours or spacing.

- **Type**: *Geist* (400–700) for everything, with tabular figures for numbers, and *Inter* for the few letters and signs Geist doesn't have. Bundled in `assets/fonts/` (SIL Open Font License, `Geist-LICENSE.txt` and `Inter-LICENSE.txt`) and registered in `pubspec.yaml`.
- **Numbers first**: the key figure on a card is the biggest thing on it; labels are small and grey.
- **Data colours mean data**: new clients are always **orange** (`seriesNew`, read through `Dt.newGreen`, a name kept from the first design) and existing clients always **blue** (`seriesExisting`, `Dt.existingBlue`), never used as decoration.
- **Status is spelled out**: a coloured status always has a word too (`StatusPill`). No coloured strips on card edges.
- **Quiet chrome**: 1px borders, no shadows, no gradients; radii 8 (buttons, inputs), 12 (cards, dialogs) and pills.
- **Layout**: a 248px sidebar with the S&A logo on desktop (collapsible), a bottom bar on phones; content up to 1680px wide (`Dt.contentMaxWidth`).

To change the look, edit the tokens in `buildAppTheme` / `Dt` — every screen follows automatically.

On phones and tablets, **Settings › Appearance › Bottom bar** lets
each person choose up to four pages for the bottom bar, reorder them, and restore
the default order. Other pages remain in **More**. Choices are stored for that
account on the device and only include pages the person may access.

The responsive review covers all main pages and major subviews, including
larger text and short landscape screens. To recreate its review screenshots:

```powershell
$env:UI_REVIEW_CAPTURE = '1'
flutter test test/responsive_ui_test.dart --update-goldens
```

Screenshots are written to `tool/shots/review/` (ignored by Git). Normal
`flutter test` runs the same layout checks without generating images.

## Signing in: personal accounts

When the app is built with the online database (Supabase), everyone signs in
with **their own username and password**:

- **Username** comes from the person's name (`Mary Wanjiku` → `mary.wanjiku`); the admin can change it.
- **Remember me** keeps the person signed in on that device for 30 days of not using the app. Unticked, they are signed out when the app closes — use that on shared computers.
- **Only an admin** creates accounts, gives roles (Admin, Admin team, Director, Team) and resets forgotten passwords, in **Settings › People › Users**. A new account (or a reset) gets a temporary password; the person chooses their own at their next sign-in.
- **Switch off** an account when someone leaves: they can't sign in, and everything they entered stays.
- **Delete** an account (Settings › People › Users › ⋮ › Delete account…) to remove it for good. Someone with daily reports can only be deleted together with their reports, so the app offers *Switch off instead*. Nobody can delete their own account or the last admin.
- The sign-in screen remembers the last **username** used on the device (never the password) and warns when **Caps Lock** is on.
- Passwords are stored **only in Supabase, as bcrypt hashes**, in a schema the app's public key can't read. Five wrong passwords in a row lock that account for 15 minutes.
- Without internet, a person can still sign in on a device where they signed in before; the app signs them in online once the connection is back.

### Turning it on (once)

1. In Supabase › SQL Editor, run `supabase/migrations/20261109090000_user_accounts.sql`. The existing admin password becomes the account **`admin`** (same password). Old app versions keep working with the shared profiles.
2. Install the new app on every device. Sign in as `admin`, then add everyone in **Settings › People › Users** (Give them passwords makes first passwords for everyone who hasn't signed in yet, in one go).
3. Once **every** device has the new app, run `supabase/migrations/20261109190000_user_accounts_step2.sql`. It switches the old shared profiles off for good.

Builds without the online database keep the four shared profiles on the device.

## Daily reports (Operations Management, phase 1)

From the Operations Management requirements brief: everyone records the work
they did each day, and management sees it without chasing WhatsApp, email or
spreadsheet updates. On the **Daily reports** page:

- **My reports** — *Add activity*: what was done, the department's measurable outputs (e.g. Applications submitted, COEs issued, Visa lodgements), status (Completed, In progress, Pending, Blocked, Escalated), priority, next action, challenge / blocker, an optional reference, and a due / follow-up date (needed for anything not completed). The person, department and time are recorded automatically. Open items stay listed until done (*Mark done*). Entries can be added up to 7 days back.
- **Overview** (department heads, the Operations Manager, admins, the director) — Today / This week / This month / any dates, by department and person: totals by status, **submission compliance** (who has and hasn't submitted), department summaries with output totals, **needs attention** (overdue, blocked, escalated), and every entry with filters and search.
- **Export** the current view as **PDF or Excel**: Daily Operations, Weekly Performance, Monthly Operations, Staff Activity, Pending Tasks or Exception / Escalation report, depending on the period and filters. Every figure comes from submitted reports, with the period and filters printed on it.

Who sees what is enforced by the online database on every request:

| Report access (Settings › People) | Sees |
| --- | --- |
| Employee | Their own reports |
| Department head | Everyone in their department |
| Operations manager | Every department |
| Admin / Director role | Every department |

Admins set up **Settings › People › Departments** (the seven from the brief to start with; rename, add, switch off, and choose the outputs each one counts) and give each person a department in **Settings › Users**. Every add, change and delete is kept in an audit trail (shown on each entry).

Reports are kept **online only** (not copied to every device), so they need an internet connection. Set up with `supabase/migrations/20261109120000_daily_reports.sql`.

For the team: department heads and the Operations Manager can **Assign task** (Overview) to anyone they can see, with a due date; it lands in that person's *My open items* marked *Assigned by …*, they update it like their own work, and whoever assigned it can still change it. Anyone who can see an entry can **comment** on it (questions, clarification, feedback). Open items are sorted by due date with *Due today* / *Overdue* labels, and their status changes in one tap. The editor has one-tap due dates (Today, Tomorrow, Friday, Next Monday), and **My week** shows your own days reported, entries, completed and output totals.

Handy extras: a **dot on Daily reports** when you haven't recorded anything today; **Ctrl+Enter** saves an activity; closing a half-filled activity asks first; **Add again today** repeats recurring work; and **Copy reminder** (Overview › Submission compliance) copies a ready-to-send message for everyone who hasn't submitted today.

Since added: assigning tasks, a review step (submitted work is approved or returned with a comment, then resubmitted), in-app notifications, and the To-do page, whose items can be sent to Daily reports. Not built yet: reminders and overdue alerts by email, and attachments.

## Updates

Installers are published in
[sa-hub-downloads](https://github.com/centiox2/sa-hub-downloads), a public
repository with nothing else in it, so this one can be private. The builds on
`main` write to it with the secret `DOWNLOADS_TOKEN`: a fine-grained GitHub
token for that repository only, with *Contents: read and write*. It runs out
on the date chosen when it was made; the builds then stop at their first step
until it's replaced, and *Downloads key check* tries it every Monday. The same
files are also put on this repository's own
releases, where versions up to 3.55.0 look.

**Windows** updates itself. The app asks GitHub about the `installer-latest`
release when it starts and every six hours while its window is open. A newer
version is downloaded in the background (about 20 MB) and only then
mentioned, in one line above the page: *Update ready*, with **Restart**.
Nothing restarts until someone chooses it. One click closes the app, installs
without windows or an administrator, and opens the new version, which shows
*What's new*. *Not now* hides that version; **Settings › Help › About** always
says how it stands and has *Check for updates*.

- **What is run**: only `SAHubSetup.exe` from the release on `sa-hub-downloads`,
  over https, once its size and SHA-256 match what GitHub worked out when the
  build uploaded it. It's checked after the download and again just before it
  runs. This proves the file is the one the build published; it doesn't
  replace code signing, which would also prove who published it.
- **Nothing lost**: changes and drafts are on the device already. Restart
  asks first if something typed may not be saved, and waits for files still
  uploading. The database is outside the program's folder and isn't touched.
- **When it fails**: offline or a broken download is quiet, and tried again
  after half an hour (three times, then every six hours). The app closes only
  once the installer is running; the installer replaces nothing while the app
  is open, and opens the app again even if it couldn't finish. After two
  failed installs of a version, the app offers the download instead. The last
  install's log is `updates\install.log` in the app's cache folder.
- **Which copies**: the one the installer put there for this person. A copy
  run from another folder, or installed for everyone on the PC, is offered
  the download. Versions before this was added are too: they need the
  installer run by hand one last time.

**Android** (64-bit phones and tablets only) does the same up to installing: a
newer `SAHub.apk` (`android-latest`, about 25 MB) is downloaded and checked in
the background, on Wi-Fi; on mobile data it's offered with its size and
downloaded when asked. **Install** hands it to Android's own installer, which
asks the person to confirm, takes only an APK signed with the same key and
keeps the app's data. The first time, Android also asks them to let S&A Hub
install apps. Versions before this was added open the download in a browser.

The *Windows update check* workflow does a real update from one version to
another on a clean machine whenever any of this changes.

## Signed builds

### Error-log database update

For an existing online database, apply
`supabase/migrations/20261118073655_error_clear_filter.sql` in the Supabase SQL
Editor. It fixes **Settings › Help › Problems reported › Clear** failing with
“DELETE requires a WHERE clause”. Applying it only replaces the function and
does not clear any reports. The server fix also works for existing app versions;
installing a new app alone does not update the online function.

Both apps are signed by GitHub Actions as they're built; the keys live only in the repository's secrets (Settings › Secrets and variables › Actions), never in the code.

Manual Windows and Android builds on a working branch publish separate GitHub
prereleases with downloadable installers/APKs. They do not replace the production
`installer-latest` or `android-latest` releases.

- **Android** — every APK is signed with the company's release key, so each new one installs over the last. Secrets: `ANDROID_KEYSTORE_BASE64` (the `.jks` file, base64), `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`. Without them the Android build stops (it won't publish an APK that can't update the installed one). **Keep a safe copy of the `.jks` file and its password**: a lost key means phones must uninstall and reinstall to get updates.
- **Windows** — the app, installer and uninstaller are signed (Authenticode, SHA-256, timestamped) when `WINDOWS_CERT_PFX_BASE64` (a code-signing certificate `.pfx`, base64) and `WINDOWS_CERT_PASSWORD` are set; production publication requires a valid signature. Manual previews can still be unsigned. The certificate comes from a certificate authority (an OV or EV code-signing certificate for Studies and Awards Limited).

## Data safety

- **SQLite** storage (WAL mode, foreign keys ON) — tables `staff`, `weeks`, `work_days`, `client_counts`.
- **Totals are never stored** — always derived from the raw rows, so they can never drift.
- **Automatic rolling DB backups** — the previous 5 sessions' database files are kept (`client_tracker.db.bak1…bak5`).
- **Automatic JSON backups** are saved to the app support directory on native devices. On the web, use Settings → Data → Back up data to download a copy.
- Restore writes a **safety copy** of current data (`before_restore_*.json`) before overwriting.
- Duplicate weeks are refused; dates are real `DateTime` objects internally and always shown as **DD/MM/YYYY** — the spreadsheet's day/month swap bug can't happen.
- Deleting staff or weeks always asks for confirmation. Deactivation (the recommended option when someone leaves) keeps all history.

## Excel export

Generates a fresh `.xlsx` from database data in the familiar layout: one section per weekday (`Staff | New | Existing` + Total row), then weekly New/Existing/Combined totals, daily average, and a per-staff weekly summary table.

## Build & run

Requires [Flutter](https://docs.flutter.dev/get-started/install/windows) (stable) with the **Visual Studio "Desktop development with C++" workload** for Windows builds.

```bash
flutter pub get
flutter run -d windows       # run on Windows
flutter build windows        # release .exe in build/windows/x64/runner/Release/
flutter test                 # unit + integration + UI smoke tests
flutter analyze              # static analysis
```

### Installing Flutter on this machine (if not already present)

1. Download the stable Windows zip from https://docs.flutter.dev/get-started/install/windows
2. Extract to `C:\src\flutter` and add `C:\src\flutter\bin` to `PATH`.
3. Install Visual Studio Build Tools with the "Desktop development with C++" workload.
4. `flutter doctor` should show Windows development ready.

### Mobile (later, no code changes needed)

```bash
flutter run -d android   # Android device/emulator
flutter run -d ios       # macOS with Xcode required
```

The layout adapts automatically: ≥900 px wide → icon rail; below → bottom navigation; the tracker switches between full-week board with analytics rail (wide) and one-day cards.

## Project structure

```
lib/
  main.dart                  # bootstrap, DB open, auto-backup
  app.dart                   # MaterialApp, responsive shell (76px icon rail)
  design/app_theme.dart      # design tokens + theme builder (single source of visual truth)
  models/staff.dart          # Staff, Week, WorkDay, ClientCount
  database/database.dart     # sqlite3 layer, schema, backup/restore
  repositories/
    staff_repository.dart
    week_repository.dart
    client_count_repository.dart   # + all derived statistics
  services/
    statistics_service.dart
    export_service.dart      # .xlsx generation
    backup_service.dart      # JSON backup/restore + auto-backups
  state/
    providers.dart           # Riverpod wiring (DB overridable in tests)
    app_state.dart           # app-wide state + AppActions
  screens/
    dashboard/
    weekly_tracker/          # incl. New Week dialog
    history/
    staff_management/
    settings/
  widgets/                   # editorial.dart (shared editorial widgets), NumericField, EmptyState, …
```

## Future-proofing

The schema and repository layer were designed so these can be added later without rewrites: cloud sync / multi-machine (JSON backups are already portable), user & company accounts, monthly/yearly analytics (month totals are implemented and derived from day data), PDF/WhatsApp/email report sharing (export service is decoupled from UI), multiple departments, and extra client categories. None of these are implemented yet by design.


## Daily AI summaries

Admin configures **Settings → Connections → AI daily summary**: enter a Gemini API key,
choose the accounts allowed to see company-wide summaries, then save. Enable the
switch if you want the daily schedule.
Keys are masked on entry, stored in Supabase Vault and never returned to the app.
An assigned account can see the whole summary, including revenue, independently
of its normal page permissions. Admin always has access. Personal to-do items,
student/staff names, descriptions and payment notes are excluded from Gemini input.

The Overview card links to **AI summary**, which keeps the latest 30 successful
daily summaries, per-page detail and the recorded aggregate facts used. Dates and
cutoff times use Africa/Nairobi. It runs server-side at **17:05**, even with the app
closed; unsuccessful days retry at 17:15 and 17:25 (maximum three scheduled attempts). Completed
days are never regenerated by scheduled retries. Expired or superseded workers cannot publish.

Admin can press **Generate report now** on Overview or AI summary at any time,
including before 5 pm and with the schedule switched off. A Gemini key must be saved
first. The button shows progress and the report refreshes automatically. Duplicate
requests share the active job. A successful manual run replaces today's displayed
report with a fresh snapshot; failed refreshes leave the last successful report
visible. Manual generation does not cancel the evening scheduled run. Assigned
readers can view reports; only Admin can request generation.

For an existing database, apply `supabase/migrations/20261118080640_daily_ai_summary.sql`
and the follow-ups `20261118082030_ai_summary_job_auth_guard.sql`,
`20261118110032_manual_ai_summary.sql`, `20261118113801_ai_report_failure_messages.sql`, `20261118114826_report_readable_details.sql`, and
`20261119053941_ai_summary_application_updates.sql` and
`20261119054824_ai_summary_staff_activity.sql`, followed by
`20261119102913_ai_summary_report_templates.sql` and `20261119105738_ai_summary_status_audit.sql`. Then deploy `supabase/functions/daily-ai-summary` with JWT verification disabled:
the function authenticates its private job token itself, with the claim/finish RPCs
restricted to `service_role`. The migration creates pg_net and uses existing
pg_cron/Vault. It starts **disabled**, with no Gemini key or non-admin assignments.
The latest security migration is `20261125064349_security_audit_hardening.sql`.
Before applying it or deploying the worker, create a Vault secret named
`ai_summary_dispatch_url` with the project's HTTPS Edge Function URL ending
in `/functions/v1/daily-ai-summary`. Set the worker's `SUMMARY_DISPATCH_SECRET`
to the same value as the existing Vault secret `ai_summary_job_token`. Keep
both values in their respective secret stores. New installations can use
`supabase/schema.sql` and provision their Airtable IDs in
`private.airtable_config`; existing databases retain their mapping.

Set `SUPABASE_URL` and `SUPABASE_KEY` as build environment variables in Vercel
and as Actions repository secrets for the installers. If hosting the web app
against a different Supabase project, update the `connect-src` origins in
`vercel.json` to match. The file storage's address is in there too: see
[docs/file-storage.md](docs/file-storage.md).

Existing sessions saved by older clients require a fresh sign-in after
upgrade. Native sign-in tokens are kept in the system credential store.
On the web the token lasts until the tab reloads or closes. The app preserves
existing browser backups for manual recovery and stops creating new copies
in browser storage.

The worker follows Google's [structured output REST contract](https://aistudio.google.com/docs/structured-output?generate-content=true).
The model is configurable; verify its availability for your key before enabling.
Gemini is called only when Admin requests a report with a saved key, or enables
the schedule. Generated text is
labelled as AI and should be checked against its recorded facts.

Validation:

```sh
flutter analyze
flutter test
npx deno check supabase/functions/daily-ai-summary/index.ts
npx deno test supabase/functions/daily-ai-summary/
npx deno run --node-modules-dir=none --no-lock -A tool/ai_summary_sql_test.mjs
npx deno run --node-modules-dir=none --no-lock -A tool/manual_ai_summary_sql_test.mjs
npx deno run --node-modules-dir=none --no-lock -A tool/security_audit_sql_test.mjs
```

The SQL suite uses an isolated PGlite database, simulated clock and Vault/network
stubs; it never contacts the production database or Gemini. It exercises access,
secret isolation, aggregates, scheduling gates, concurrency and retry limits.
The live database's RPC-based account system intentionally exposes token-checking
SECURITY DEFINER entry points to anon/authenticated, while private tables have no
client policies. Supabase's corresponding advisor notices are expected for this
architecture; worker claim and persistence RPCs are service-role-only. The manual
request RPC validates the signed-in Admin token before queuing any work.

The app opens on **Home** (`AppTab.start`, `lib/screens/home/`): what needs the person (tasks, reviews, returned work, mentions, leave, students, documents), their day, every page they have, and what they opened last on this device. Everyone always has it, so it is not one of the pages given to a role or account. The Overview, the page of figures, keeps its older name `AppTab.home`, which accounts and roles store online.

Overview retains its client KPIs, daily chart/table and client-mix graph, plus revenue, applications, AI summary, one staff count and one card with the current user’s open personal and shared team to-do items. It omits separate History, Reports, Settings and staff-performance summaries.

AI reports now default to `gemini-3.5-flash-lite`, verified with this project’s key. Temporary provider overload/network failures receive at most three attempts with bounded backoff within an 85-second generation budget. Authentication, model-access and quota failures fail promptly with safe, actionable messages. Raw provider bodies and credentials are never included in app errors.

The Staff section lists people with recorded client counts, work-item activity, or report submissions that day, including configured output totals. Named activity is shown to authorized report readers and excluded from Gemini input.

The report opens in **Quick View**. **Detailed report** has a navigable section index with a pipeline chart, recorded staff work, status history and milestones. The status history shows the client, time and transition. Both views use the same database snapshot. When several application movements qualify for the brief, Gemini chooses among the recorded facts. A single qualifying movement can be used directly. Older reports retain their original Summary and Detailed report views.

## Device diagnostics

Open **Settings → Help → Diagnostic log** to inspect the last 160 recorded
startup, navigation, cloud-sync and AI-report events. Use **Errors only** or
**Copy log** to share the relevant entries. Unexpected Dart and Flutter errors
include the exception type and available app stack frames. The log stores no
request payloads, credentials or record contents. An abrupt OS termination
can leave only the events recorded before the process stopped.

## Student tracker

**Student tracker** shows the students in the Airtable base's **STUDENT TRACKER** table (read online, never edited from the app):

- **Reading:** at 9 am, 1 pm and 5 pm on weekdays (what changed, about 1 call each) and in full early every Monday (about 9 calls). Student reads stop at 650 of the month's 1000 Airtable calls so Applications keeps the rest; an admin or manager can read now from *Who sees what*.
- **My students:** each person's students are the ones whose **POC** is their first name (one letter off still matches, so "Willma" is Wilma; "Visa (Tori)" is Tori's, at the visa stage). An admin or manager can match any name by hand.
- **Who sees what:** everyone sees each student's name, status, department and contact person. The contact person, admins, directors, managers and anyone given *sees every student* see everything. Admins and managers can share more columns with everyone.
- **The page:** *My students* and *All students* tabs; four counts (In progress, On hold, Visa granted, Stopped) that list those students when tapped; search, Status, Department, Contact person and Sort; then the students grouped by status, each with its department and contact person in Airtable's own tag colours, the latest step reached and the newest notes entry. Tap a student for their progress, checklist and whole notes. On phones the filters fold under *Filters and sort*.
- Students marked *NO FURTHER TRACKING NEEDED* are under **Finished**, read only when that's tapped.
- **Fast and light:** the list carries only the newest notes entry (the whole notes load when a student is opened), and the app keeps what it read while it's open, so coming back to the page only asks whether anything changed (a few hundred bytes).
- It's a page like any other: someone with a hand-picked page list needs **Student tracker** ticked in Settings › People › Users.

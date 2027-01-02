# Inbox

The office's chats: between two people, in groups, and the conversations of
tasks under a filter of their own. Everyone with an account has it.

## Who can open what

- A chat is read only by the people in it. An admin who isn't in it can't
  open it in the app, and no page or function gives it to them.
- Anyone starts a group. Its maker manages it (its name and its people) and
  can make others managers too. A group always has a manager; when the last
  person leaves, the group is deleted.
- Someone taken out of a group sees nothing of it any more, and the app
  forgets what it had read.
- Something shared (a task, a record, a student, revenue…) is a link with a
  card. The online database looks the card up for **each reader**: who can't
  open the thing itself sees only that something was shared.

## What can be shared

The + of the message box opens one window with a tab for each kind: tasks,
records (of any table, those opened lately first), revenue (a period, or one
payment), news and pages. Students, clients and whole tables have no tab of
their own: a record of a table is the same thing. Links to them from before
still open.

## More in a chat (3.48)

All of it is in `20270203090000_inbox_more.sql`; every function checks that the
person is in the chat (`private.inbox_me`).

- **Kept at the top**: one message a chat, by anyone who may write there.
- **Stars** are each person's own; the Inbox's ⋯ lists them.
- **Several messages** (30 at most) are sent on, copied, starred or deleted at once:
  all of them, or none.
- **Sent later**: the message and its files wait online, so the device needn't be on.
  A job each minute sends what's due as that person, if they are still in the chat;
  one that can't go stays with the reason. Others see nothing of it until it's sent.
- **Polls** are messages; their votes are kept apart, and everyone in the chat sees who
  chose what. Whoever asks may have it end by itself, let others add answers, or keep
  votes secret (`20270211090000_poll_more.sql`): then the online database tells nobody
  who chose what, whoever asked included, only how many did. These choices are kept
  with the poll's text, encrypted.
- **A group's picture and description**, by its managers. The app makes the picture
  256 pixels across.
- **Announcements**: one chat with everyone in it (`office`). Admins write, nobody
  leaves, and admins see how many have read each.
- **Status and last seen**: `inbox_here` is called about once a minute while the app is
  in front. Whoever hides when they were last here doesn't see it of others either.
- **Room** (Settings › Data, admins): how much the files take, only sizes. Clearing old
  ones takes their data out for good; the message says what was there.
- New chats show on Home, and messages are found with Ctrl+K.

## Message templates (3.49)

Words kept to send again (`private.message_templates`): one's own, and the
office's, which admins and department heads make. `[first name]`, `[full
name]`, `[country]`, `[contact person]` and `[my name]` are filled in by the
app; anything else in square brackets is for whoever sends it.

- For a client: the speech bubble on their page
  (`lib/screens/templates/message_client.dart`). It opens WhatsApp or an email
  with the message in it; the app itself sends nothing.
- On Tools › Templates since 3.50 ([tools.md](tools.md)), to be copied, filled in,
  or pasted in many at once. They're for clients, so the message box of a chat no
  longer has them.

They're read online when first wanted, never at the start.

## How it's stored

Words, file names and files are encrypted before they are written, with a key
kept apart from the tables, in the database's vault. A copy of the tables
alone can't be read. This is **not end-to-end encryption**: the server opens
messages to send them to the people in the chat, so whoever runs the online
database's project could get to the key. Don't call it end-to-end.

Notifications on phones carry the first words of a message through Google's
service, as every app's do.

All files of the Inbox together take 250 MB at most, 10 MB each. Deleting a
message deletes its files.

## Where things are

| What | Where |
| --- | --- |
| Tables, rules, functions (`inbox_…`) | `supabase/migrations/20270126090000_inbox.sql` |
| Typing in the list, payments | `supabase/migrations/20270128090000_inbox_polish.sql` |
| Their test | `tool/inbox_sql_test.mjs` |
| What the server answers | `lib/models/inbox.dart` |
| Asking the server | `lib/services/inbox_service.dart` |
| List, chat, groups | `lib/screens/inbox/` |
| The conversation itself | `lib/screens/daily_reports/chat/`, the same as a task's; `chat_source.dart` says where it lives |
| Sharing | `lib/screens/inbox/share_things.dart`, `chat_shared_card.dart` |
| Tests | `test/inbox_test.dart`, `test/inbox_fake.dart` |

## Staying light

A chat opens with its newest 60 messages and reads older ones as one scrolls
back; closed, it starts from the newest again. Twenty chats at most are kept
in memory. The list is only read while the Inbox is on screen; elsewhere the
app only knows how many chats have something new.

Who is typing shows in the list as well, for the tasks too: a second bell rings
when someone starts or stops, and the list asks where (`inbox_typing`) only while
it's on screen. The bell's row number says which bell it was (`CloudChange.bell`).

## In a conversation

The Inbox and the tasks share one conversation (`daily_reports/chat/`), so both have
all of this (`20270201090000_inbox_better.sql`):

- Reactions with any of the app's 48 emoji (`appEmoji`). The database takes the same
  ones (`private.emoji_ok`): change both together.
- Ticks: one while whoever it's for is offline, two once it's with them, two in colour
  when they've opened it (`ChatTicks`). In a group: once that's so for everyone. Their
  app asks for its numbers each minute (`report_badge`), kept in `private.chat_got`;
  someone who asked within 150 seconds is online, and what's sent to them has two ticks
  at once. Coming back rings the bell when something waited, for the sender's ticks.
  Someone whose account was turned off doesn't hold a group's ticks back.
- Who has seen a message, a swipe or Up to answer or change one, voice messages at
  1, 1.5 or 2 times the speed.
- Reading further up, nothing jumps: new messages are counted on the button that goes
  to the newest.
- What is being written is kept on the device and shows in the list as a draft.
- In the Inbox only: search in one chat (`inbox_search` with `p_chat`), and its photos,
  files and links (`inbox_things`, `chat_things.dart`).

How it looks is the app's own (4.0): the list and the open chat are two cards on the
page. Behind the messages is a quiet wallpaper (`chat_wallpaper.dart`): the office's
drawings in one grey, about 1.1:1 against the paper, far apart, without gold; plain with
“Lighter on this device” or high contrast. Your messages are pale blue, others' white
with an edge (`ChatColors`, made from `context.clarity`); several by one person within five minutes
go together, with the time over them (others) or the time and ticks under the last
(yours). With a mouse the message box has the words over the buttons, with a finger all
of it is one line. Tasks show the same conversation.

What moves is in `chat_motion.dart`. All of it follows the device's setting for less
movement, plays once when something happens, and keeps nothing for a row or message
that nothing happens to. Only the typing dots go on, for a minute at most.

On phones the conversation is moved with the keyboard as a picture and laid
out once, when the keyboard is there (`lib/widgets/keyboard_lift.dart`).

The online database rings a bell for the people in a chat, saying only that
something is new, not what or whose. A slow check every now and then is for
when the bell is missed.

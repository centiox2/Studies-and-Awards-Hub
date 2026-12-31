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
- Ticks: one is sent, two has reached everyone's app, three everyone has opened it
  (`ChatTicks`). Reached means their app has asked for its numbers since
  (`report_badge`, each minute while it runs and when the bell rings), kept in
  `private.chat_got` without ringing for it. It never goes back when they go offline.
  Someone whose account was turned off doesn't hold a group's ticks back.
- Who has seen a message, a swipe or Up to answer or change one, voice messages at
  1, 1.5 or 2 times the speed.
- Reading further up, nothing jumps: new messages are counted on the button that goes
  to the newest.
- What is being written is kept on the device and shows in the list as a draft.
- In the Inbox only: search in one chat (`inbox_search` with `p_chat`), and its photos,
  files and links (`inbox_things`, `chat_things.dart`).

What moves is in `chat_motion.dart`. All of it follows the device's setting for less
movement.

On phones the conversation is moved with the keyboard as a picture and laid
out once, when the keyboard is there (`lib/widgets/keyboard_lift.dart`).

The online database rings a bell for the people in a chat, saying only that
something is new, not what or whose. A slow check every now and then is for
when the bell is missed.

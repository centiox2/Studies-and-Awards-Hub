# Tools

One page for what helps with the work and belongs to no other page. Everyone
has it (`AppTab.converter`, the name it was given when it was only the file
converter: it's stored online with each person's pages, so it stays). The
tabs are in `lib/screens/tools/tools_view.dart`; `openTool(ref, view)` opens
one from elsewhere.

| Tab | What it's for | Kept |
| --- | --- | --- |
| Converter | Files into other files | On the device only |
| Costs | What a course costs a client | Online |
| Templates | Messages sent to clients again and again | Online |
| Forms | Files and links sent to clients | Online |
| Links | Pages online everyone needs again and again | Online |
| Currencies | One amount in another currency, and the rate's past | Rates read once a day |

## Who may do what

Everyone uses all of it. The office's courses, figures, templates and forms
are changed by admins and heads of department (`private.keeps_office`).
Anyone keeps templates and worked-out costs of their own, which only they
see.

**Links** are everyone's: anyone adds one, and whoever added it, an admin or a
head of department changes or deletes it. The same page can't be added twice, and
a link with a name before its host (`https://bank.example@elsewhere`) is refused,
because it hides where it goes. Quick search (Ctrl+K) finds them too.

## Costs

- A **course** is a list of costs. Each is in shillings or in the course's
  currency, belongs to a group, and is on or off (off: there to be ticked
  for a client who needs it).
- Opening a course begins a working copy (`costWorkProvider`). The course
  itself changes only when someone who may saves it as a course.
- The rate is the office's (Office figures); with none set, the day's. It
  can be typed over for one client.
- Each cost is rounded to whole shillings and then added up, so the client's
  copy always adds up to its total.
- **Money to show in the bank**: a year's living + a return ticket + health
  cover for the length of the course + the first year's tuition, less the
  tuition that is ticked as paid. The office's figures are Australia's; for
  another country they're typed.
- The client's copy (`CostSlip`) is always light and always the same size,
  because it's sent as a picture.

The real prices and figures are only in the online database. This repository
is public: tests and examples use made-up ones.

## Pictures of the forms

A form's card shows the top of its first page (`lib/services/form_previews.dart`).
Each device reads a form once to draw it and keeps the small picture in its own
database, so looking at the forms again costs nothing. Links, old Word and Excel
files and files with a password show an icon.

## Sending to a client

Android hands the file to WhatsApp. WhatsApp on Windows takes nothing from
another app, so there the file or picture is copied and WhatsApp opened: the
person chooses the chat and presses Ctrl+V. Nothing is ever sent by the app
itself.

## Limits

Links: 500. Forms: 200 of them, 10 MB each, 100 MB in all; programs and scripts are
refused. Templates: 300 a person, 4,000 characters each, 100 pasted at once.

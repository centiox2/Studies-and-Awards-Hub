# Version 4.0: one client file

The plan for 4.0. Nothing here is released before 4.0; the work is on the
branch `v4`. What's built is marked.

| Part | State |
|---|---|
| Lighter on this device (Settings › Appearance) | built |
| Moving drawings on Home's and Updates' banners | built |
| A. Who is who | built (20270218090000) |
| B. One path | built (20270218090000) |
| C. The client page | built: the student window with the path on top and All records |
| D. Home by job | built (20270219090000), see what is not below |

A client link (a page the client opens themself) is set aside for after 4.0.

## A. Who is who

A client is in several tables, typed by different people. A **client** is one
person; their records stay where they are and are *linked* to them.

- Online: `private.clients` (a number, the name to show) and
  `private.client_records` (the client, which table and record, or an
  application or a payment, how it was linked and by whom). A record belongs
  to one client at most.
- Linked by itself: the full name is the same (capitals, signs and the order
  of the words don't matter), it has at least two words, and nothing
  speaks against it (another phone, e-mail or date of birth).
- Asked first: a letter or two different, a middle name missing, a word
  shared by both with the same phone. "Is this the same person?": Same
  person, Someone else, Not sure.
- "Someone else" is remembered, so it isn't asked again. Every link can be
  undone, and says who made it and when.
- Nothing is written to the tables or to Airtable, ever.
- A sponsor or a parent is not the client: only the columns with the
  client's own name are used.
- Who answers: the person looking after the client, their head, and admins.
- New and changed records are matched as they come in.

**Rights.** The page is put together for the person asking: a table they
can't open, a column they may not see and payments without the Revenue right
are left out on the server, not hidden in the app. A question never shows a
name from a table the person can't open.

## B. One path

Enquiry → Applied → Offer → Fees paid → COE or CAS → Visa lodged →
Visa decision → Departed

- Worked out from what the office already fills in: first the date of the
  step, wherever it's kept; without a date, a status that says so (shown
  as done, "no date").
- Two tables with different dates: the earliest counts for the first
  attempt, and the page says that they differ.
- The path is for one country and one attempt. A refusal shows on Visa
  decision; lodging again starts a second attempt below it, and the first
  stays readable.
- On hold, withdrawn and refunded are said beside the path, not as steps.
- Training and visitors' visas without an application have no path, only
  their records.
- Which column means which step is kept in a list an admin can read and
  change, so a renamed column is put right without a new version.

## C. The client page

As drawn: the navy header with who looks after them, the path with its
dates, then Overview, History, Messages and files, and All records. It
replaces the student window; every link to a student opens it. The first look
comes from what's on the device, the rest fills in. Only the page in view is
loaded (it has to stay light).

## D. Home by job

Each department starts with cards that suit its work. Everyone can still move,
hide and add cards (Customise), and what somebody already arranged stays.

| Department | First on Home |
|---|---|
| Student counselors | My clients by step; no news for 30 days; to call today |
| Applications | Waiting for an offer; waiting for COE or CAS; offers to sign |
| Compliance | Checks waiting; papers with an issue; visa audits to do |
| Client relations | New clients to welcome; referrals to follow up |
| IELTS and German | Clients in training; exams booked |
| Business development | Applications and offers by school |
| Admin and finance | Payments without a client; refunds in progress |
| Sacco and welfare | Statements maturing this month; funds to return |
| Directors | Key figures; clients by step; visa results; departments |

Built as two cards. **Clients by step** (mine, the department's, everyone's;
a press shows who, the longest waiting first) is for everybody with Students.
**Waiting in the tables** is for the departments in `private.home_jobs`:
client relations, compliance, Sacco and welfare, admin and finance; admins see
all of it. Calls for today and clients without news are in Needs you already.
Not built: exams booked, applications by school (Applications has that) and
payments without a client (Revenue has those).

An offer letter that is late is said by the server on working mornings
(`offers_wait_run`), so also with the app closed.

Somebody who leads a department also gets what waits for their approval.

## Order of work

1. A, with tests of every rule on made-up names, then a trial count on the
   server that only reads.
2. B, and the list of which column means which step.
3. C, then D.
4. Code review, memory compared with 3.54, pictures, release on a yes.

The migrations only add; each is applied to the live database at the release.

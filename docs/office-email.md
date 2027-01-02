# Keeping others from sending e-mail as the office

Anyone can write any address as the sender of an e-mail. Three records at the
company that holds the office's web address (its DNS) let the receiver check,
and say what to do with a forged one. They're put in by whoever manages the
address; the app can't do it. Nothing needs changing in the app.

| Record | What it says |
|---|---|
| **SPF** | which services send the office's mail |
| **DKIM** | each mail carries a signature that only the office's service can make |
| **DMARC** | what to do with mail that fails both, and where to report it |

## In this order

1. **List what sends mail in the office's name**: the mailbox service (Google
   Workspace or Microsoft 365), and anything else, such as a newsletter, a form
   on the website or the accounts software. One that is forgotten is what goes
   wrong later.
2. **SPF**: one TXT record on the address itself. With Google alone:
   `v=spf1 include:_spf.google.com ~all`. With Microsoft alone:
   `v=spf1 include:spf.protection.outlook.com ~all`. More services go in the
   *same* record: two SPF records count as none.
3. **DKIM**: made in the mailbox service, which shows the record to put in.
   Google: Admin console › Apps › Google Workspace › Gmail › Authenticate
   e-mail, then **Start authentication** once the record is there. Microsoft:
   Defender portal › Email authentication settings › DKIM.
4. **DMARC, only watching**: a TXT record named `_dmarc` with
   `v=DMARC1; p=none; rua=mailto:` and a mailbox that someone reads. Mail goes
   on as before; reports show who sends as the office.
5. **After two to four weeks**, when the office's own mail passes in the
   reports: `p=quarantine` (forged mail goes to spam), and some weeks later
   `p=reject` (it isn't delivered).

To check: send a mail to a Gmail address, open it there and choose **Show
original**. SPF, DKIM and DMARC should each say PASS.

An address the office owns but sends nothing from: `v=spf1 -all` and
`v=DMARC1; p=reject`, so nobody else uses it.

## What it doesn't stop

An address that only looks like the office's, and a name without the right
address ("Director", from a private mailbox). So: money and passwords are
never settled by e-mail alone. Call the person, or ask in the app, where who
wrote is known for certain.

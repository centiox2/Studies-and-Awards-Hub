# Languages

The app is written in English and can show its own words in Swahili:
Settings › Language, kept on each device.

- `lib/l10n/swahili.dart`: the phrases, by the English ones in the pages. One
  that isn't there shows in English, so a missing one never breaks a page.
- `lib/l10n/words.dart`: `TrText('Save')` in place of `Text('Save')`, and
  `tr('Save')` where a plain string is needed.
- `lib/l10n/language.dart`: the choice on this device. Changing it draws every
  page again where it is.

The shared parts (`AppButton`, `AppWindow`, `AppPanel`, `AppField`…)
translate their own labels, so a page made of them needs nothing more than its
phrases in the list.

## What stays as it is

Names, titles, notes, chat messages and anything else people type; Airtable's
columns and tags; dates; reports, printed pages and Excel files; notifications
(the server writes them). Sentences with numbers or names in them
("4 to do, 1 overdue") are still in English.

The shared parts translate what they're given: for a title somebody wrote (a
group's name, a poll's question) say so with `typed: true`.

Never give `tr` or `TrText` something a person wrote: a task called "Save"
would be translated too.

## Adding phrases

Add the English phrase exactly as the page has it, with the Swahili beside it,
in alphabetical order. The words used for things should stay the same: task =
kazi, chat = gumzo, client = mteja, student = mwanafunzi, contact person =
mhudumu, leave = likizo, review = ukaguzi.

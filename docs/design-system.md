# The design system in short

Everything a page shows comes from two places:

- `lib/design`: colours (`context.clarity`), letters (`AppText`, through the
  theme's `textTheme`), sizes for a mouse or a finger (`context.sizes`),
  corners and gaps (`Dt`).
- `lib/widgets` and `lib/widgets/parts`: buttons, fields, searches
  (`SearchField`), lists, tags,
  people, windows (`showAppDialog`, `AppDialog`), loading (`AppLoading`,
  `LogoLoading`, `Skeleton`, `whileWorking`), messages.

All of them are shown in the app under Settings › Help (admins).

The navy panels with the office's drawings (sign-in, Home, Settings › Updates) take
their colours from `NavyPanel` (`lib/design/navy_panel.dart`); nothing else is navy but
the main button and the counts.

## The check

`dart run tool/style_check.dart` runs with every push. It fails when a page
makes its own:

| Rule | Instead |
| --- | --- |
| colour | `context.clarity`: text, border, accent, `tone(…)`, `person(…)` |
| letters | a style of the theme, or `AppText` |
| weight | 400, 500 or 600 |
| corner | `Dt.rMark` 3 (bars of a chart), `rTag` 4, `rInner` 6, `rSm` 8, `rMd` 12, `rLg` 16, `rPill` |
| loading | `AppLoading`, `LogoLoading`, `Skeleton`, `whileWorking` |
| window | `showAppDialog` with an `AppDialog` |

What was there before the check is counted in `tool/style_baseline.json`. A
file may have fewer, never more. After tidying one, run
`dart run tool/style_check.dart --update`.

A line that really has to differ ends with why: `// style: the bank's colour`.

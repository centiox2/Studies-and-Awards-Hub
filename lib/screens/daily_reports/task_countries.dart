import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../state/app_state.dart';
import '../../services/news_service.dart' show NewsCountry;
import '../news/country_flag.dart';
import '../../l10n/words.dart';

/// A task country's name and flag ('uk' → United Kingdom).
NewsCountry? taskCountry(String id) => NewsCountry.of(id);

/// "Australia, Canada": the countries a task is about, by name.
String countryNames(List<String> ids) =>
    [for (final id in ids) ?taskCountry(id)?.label].join(', ');

/// A task's flags in a row (nothing when it has none); pointing at them
/// names the countries.
class TaskFlags extends StatelessWidget {
  const TaskFlags(this.ids, {super.key, this.height = 12, this.named = true});

  final List<String> ids;
  final double height;

  /// Names them when pointed at (off where what holds them already does).
  final bool named;

  @override
  Widget build(BuildContext context) {
    final countries = [for (final id in ids) ?taskCountry(id)];
    if (countries.isEmpty) return const SizedBox.shrink();
    final flags = Semantics(
      label: 'Countries: ${countryNames(ids)}',
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, c) in countries.indexed) ...[
              if (i > 0) SizedBox(width: height * 0.3),
              CountryFlag(c, height: height),
            ],
          ],
        ),
      ),
    );
    return named ? Tooltip(message: countryNames(ids), child: flags) : flags;
  }
}

/// The six countries as chips with their flags, the chosen ones ticked.
/// [onChanged] gets the new list (none: shown, can't be changed).
class CountryPicker extends StatelessWidget {
  const CountryPicker({
    super.key,
    required this.chosen,
    this.onChanged,
    this.keyPrefix = 'country',
    this.columns = false,
  });

  final List<String> chosen;
  final ValueChanged<List<String>>? onChanged;
  final String keyPrefix;

  /// In two even columns (a narrow panel) rather than flowing.
  final bool columns;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final chips = [
      for (final id in taskCountryIds)
        if (taskCountry(id) case final country?) _chip(theme, id, country),
    ];
    if (!columns) return Wrap(spacing: 6, runSpacing: 6, children: chips);
    // A narrow side panel: two even columns, not ragged rows.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < chips.length; i += 2)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
            child: Row(
              children: [
                Expanded(child: chips[i]),
                const SizedBox(width: 6),
                Expanded(
                  child: i + 1 < chips.length
                      ? chips[i + 1]
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _chip(ThemeData theme, String id, NewsCountry country) {
    final c = Clarity.of(theme);
    final on = chosen.contains(id);
    final enabled = onChanged != null;
    return Tooltip(
      message: on ? 'Remove ${country.label}' : 'Add ${country.label}',
      child: Semantics(
        button: true,
        toggled: on,
        enabled: enabled,
        label: country.label,
        excludeSemantics: true,
        child: Material(
          color: on ? c.accentSoft : c.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Dt.rSm),
            side: BorderSide(color: on ? c.accent : c.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('$keyPrefix-$id'),
            onTap: enabled
                ? () => onChanged!(
                    cleanCountries(
                      on ? chosen.where((x) => x != id) : [...chosen, id],
                    ),
                  )
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                mainAxisSize: columns ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  CountryFlag(country, height: 13),
                  const SizedBox(width: 8),
                  Flexible(
                    fit: columns ? FlexFit.tight : FlexFit.loose,
                    child: Text(
                      // Two columns are narrow: "UK" for the long one.
                      columns && id == 'uk' ? 'UK' : country.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: enabled ? c.text : c.textMuted,
                        fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                  if (on) ...[
                    const SizedBox(width: 6),
                    Icon(Icons.check, size: 14, color: c.text),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A menu of the six countries with their flags, ticked when chosen; it
/// stays open while you pick. [builder] draws what opens it.
class CountryMenu extends StatelessWidget {
  const CountryMenu({
    super.key,
    required this.chosen,
    required this.onChanged,
    required this.builder,
    this.keyPrefix = 'country',
  });

  final List<String> chosen;
  final ValueChanged<List<String>> onChanged;
  final Widget Function(BuildContext context, MenuController menu) builder;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final c = Clarity.of(Theme.of(context));
    return MenuAnchor(
      alignmentOffset: const Offset(0, 4),
      menuChildren: [
        for (final id in taskCountryIds)
          if (taskCountry(id) case final country?)
            MenuItemButton(
              key: ValueKey('$keyPrefix-$id'),
              closeOnActivate: false,
              leadingIcon: CountryFlag(country, height: 14),
              trailingIcon: SizedBox(
                width: 18,
                child: chosen.contains(id)
                    ? Icon(Icons.check, size: 18, color: c.text)
                    : null,
              ),
              onPressed: () => onChanged(
                cleanCountries(
                  chosen.contains(id)
                      ? chosen.where((x) => x != id)
                      : [...chosen, id],
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.only(right: 24),
                child: Text(country.label),
              ),
            ),
        if (chosen.isNotEmpty) ...[
          const Divider(height: 9),
          MenuItemButton(
            key: ValueKey('$keyPrefix-clear'),
            leadingIcon: Icon(Icons.close, size: 16, color: c.textSecondary),
            onPressed: () => onChanged(const []),
            child: const TrText('Clear'),
          ),
        ],
      ],
      builder: (context, menu, _) => builder(context, menu),
    );
  }
}

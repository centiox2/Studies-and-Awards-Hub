import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../repositories/application_repository.dart';
import '../../services/students_service.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/chart_tip.dart';
import '../../widgets/panels.dart';
import 'application_parts.dart' show studentsForApplication;

/// How applications made in a time turned out: offer letters, COEs and,
/// through Student tracker, visas granted.
class Conversion {
  Conversion({
    required this.applied,
    required this.offers,
    required this.coes,
    required this.visas,
    required this.medianOfferDays,
  });

  final int applied;
  final int offers;
  final int coes;

  /// Null when Student tracker can't be read.
  final int? visas;

  /// Days from application to offer letter, the middle one (null: none).
  final int? medianOfferDays;

  static double rate(int part, int whole) => whole == 0 ? 0 : part / whole;
}

/// An offer letter came: dated, or its status is past that.
bool hasOffer(Application a) =>
    a.offerDate != null || ApplicationRepository.isPastOffer(a.status);

/// A COE came: dated, or marked done.
bool hasCoe(Application a) =>
    a.coeDate != null || ApplicationRepository.isDone(a.status);

/// [apps] applied for from [from] (inclusive) to [to] (exclusive), and how
/// many got that far. [students] (with [links]) count the visas; null
/// leaves them out.
Conversion conversionOf(
  Iterable<Application> apps, {
  required DateTime from,
  required DateTime to,
  List<Student>? students,
  Map<String, String?>? links,
}) {
  var applied = 0, offers = 0, coes = 0, visas = 0;
  final days = <int>[];
  for (final a in apps) {
    final d = a.appDate;
    if (d == null || d.isBefore(from) || !d.isBefore(to)) continue;
    applied++;
    if (hasOffer(a)) {
      offers++;
      final o = a.offerDate;
      if (o != null && !o.isBefore(d)) days.add(o.difference(d).inDays);
    }
    if (hasCoe(a)) coes++;
    // Only the application that got the student there: one student with
    // three applications and one visa is one visa, never more than COEs.
    if (students != null &&
        hasCoe(a) &&
        studentsForApplication(
          a,
          students,
          links,
        ).any((s) => s.stage == StudentStage.granted)) {
      visas++;
    }
  }
  days.sort();
  return Conversion(
    applied: applied,
    offers: offers,
    coes: coes,
    visas: students == null ? null : visas,
    medianOfferDays: days.isEmpty ? null : days[days.length ~/ 2],
  );
}

/// The Applications quick view's Conversion card: the last 3, 6 or 12
/// months of applications as a funnel, with each person's rates.
class ConversionPanel extends ConsumerStatefulWidget {
  const ConversionPanel({super.key, required this.apps});
  final List<Application> apps;

  @override
  ConsumerState<ConversionPanel> createState() => _ConversionPanelState();
}

class _ConversionPanelState extends ConsumerState<ConversionPanel> {
  int _months = 6;
  bool _asked = false;

  @override
  void initState() {
    super.initState();
    // Visas come from Student tracker: read it (quietly) when allowed.
    if (ref.read(availableAppTabsProvider).contains(AppTab.students)) {
      ref.read(studentLinksProvider.notifier).ensure();
      if (ref.read(studentsCacheProvider) == null) _readStudents();
    }
  }

  Future<void> _readStudents() async {
    if (_asked) return;
    _asked = true;
    try {
      final data = await ref.read(studentsProvider).read();
      if (mounted) ref.read(studentsCacheProvider.notifier).put(data);
    } catch (_) {
      // Visas are left out.
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final now = DateTime.now();
    final to = DateTime(now.year, now.month, now.day + 1);
    final from = DateTime(now.year, now.month - _months + 1);
    final students = ref.watch(studentsCacheProvider)?.students;
    final links = ref.watch(studentLinksProvider);
    final all = conversionOf(
      widget.apps,
      from: from,
      to: to,
      students: students,
      links: links,
    );
    // Each person's, busiest first.
    final byWho = <String, List<Application>>{};
    for (final a in widget.apps) {
      final d = a.appDate;
      if (d == null || d.isBefore(from) || !d.isBefore(to)) continue;
      final who = a.assignee.trim().isEmpty ? 'No one' : a.assignee.trim();
      byWho.putIfAbsent(who, () => []).add(a);
    }
    final people =
        [
          for (final e in byWho.entries)
            (
              e.key,
              conversionOf(
                e.value,
                from: from,
                to: to,
                students: students,
                links: links,
              ),
            ),
        ]..sort((a, b) {
          final n = b.$2.applied.compareTo(a.$2.applied);
          return n != 0 ? n : a.$1.compareTo(b.$1);
        });

    String pct(int part, int whole) =>
        whole == 0 ? '—' : '${(100 * part / whole).round()}%';

    final steps = [
      ('Applied', all.applied, c.textSecondary),
      ('Offer letter', all.offers, c.accent),
      ('COE', all.coes, c.seriesExisting),
      if (all.visas != null) ('Visa granted', all.visas!, c.positiveFg),
    ];

    // The columns of the people's figures: closer on a phone, so the names
    // keep their room.
    final figure = MediaQuery.sizeOf(context).width < 480 ? 46.0 : 58.0;

    Widget funnelRow(int i) {
      final (label, n, colour) = steps[i];
      final share = Conversion.rate(n, all.applied);
      final fromLast = i == 0 ? null : pct(n, steps[i - 1].$2);
      return Padding(
        key: ValueKey('conversion-step-$i'),
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: ChartTip(
          message: i == 0
              ? '$n applications'
              : '$n of ${all.applied} applications (${pct(n, all.applied)}); '
                    '$fromLast of those at ${steps[i - 1].$1.toLowerCase()}',
          child: Row(
            children: [
              SizedBox(
                width: 104,
                child: Text(label, style: theme.textTheme.bodyMedium),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) => Stack(
                    children: [
                      Container(
                        height: 22,
                        decoration: BoxDecoration(
                          color: c.track,
                          borderRadius: BorderRadius.circular(Dt.rSm),
                        ),
                      ),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                        height: 22,
                        width: all.applied == 0
                            ? 0
                            : (box.maxWidth * share).clamp(4, box.maxWidth),
                        decoration: BoxDecoration(
                          color: colour.withValues(alpha: i == 0 ? .35 : .85),
                          borderRadius: BorderRadius.circular(Dt.rSm),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 44,
                child: Text(
                  '$n',
                  textAlign: TextAlign.right,
                  style: Dt.tab(theme.textTheme.labelLarge!)
                      .copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              SizedBox(
                width: 48,
                child: Text(
                  i == 0 ? '' : pct(n, all.applied),
                  textAlign: TextAlign.right,
                  style: Dt.tab(muted!),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final header = Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SegmentedButton<int>(
          key: const ValueKey('conversion-range'),
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(value: 3, label: Text('3 months')),
            ButtonSegment(value: 6, label: Text('6 months')),
            ButtonSegment(value: 12, label: Text('12 months')),
          ],
          selected: {_months},
          onSelectionChanged: (v) => setState(() => _months = v.first),
        ),
      ],
    );

    return AppPanel(
      key: const ValueKey('apps-conversion'),
      title: 'Conversion',
      subtitle: 'Applications made in the time chosen, and how far they got',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            const SizedBox(height: 12),
            if (all.applied == 0)
              Text('No applications in this time.', style: muted)
            else ...[
              for (var i = 0; i < steps.length; i++) funnelRow(i),
              const SizedBox(height: 6),
              Wrap(
                spacing: 16,
                runSpacing: 4,
                children: [
                  if (all.medianOfferDays != null)
                    Text(
                      'Offer letters take ${all.medianOfferDays} days '
                      '(middle case)',
                      key: const ValueKey('conversion-offer-days'),
                      style: muted,
                    ),
                  if (all.visas == null)
                    Text('Visas show for those who see Students', style: muted),
                ],
              ),
              if (people.length > 1) ...[
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'By person',
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    for (final h in [
                      'Applied',
                      'Offer',
                      'COE',
                      if (all.visas != null) 'Visa',
                    ])
                      SizedBox(
                        width: figure,
                        child: Text(
                          h,
                          textAlign: TextAlign.right,
                          style: muted,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                for (final (who, conv) in people.take(8))
                  Padding(
                    key: ValueKey('conversion-who-$who'),
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            who,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                        SizedBox(
                          width: figure,
                          child: Text(
                            '${conv.applied}',
                            textAlign: TextAlign.right,
                            style: Dt.tab(theme.textTheme.bodyMedium!),
                          ),
                        ),
                        SizedBox(
                          width: figure,
                          child: Text(
                            pct(conv.offers, conv.applied),
                            textAlign: TextAlign.right,
                            style: Dt.tab(theme.textTheme.bodyMedium!),
                          ),
                        ),
                        SizedBox(
                          width: figure,
                          child: Text(
                            pct(conv.coes, conv.applied),
                            textAlign: TextAlign.right,
                            style: Dt.tab(theme.textTheme.bodyMedium!),
                          ),
                        ),
                        if (conv.visas != null)
                          SizedBox(
                            width: figure,
                            child: Text(
                              pct(conv.visas!, conv.applied),
                              textAlign: TextAlign.right,
                              style: Dt.tab(theme.textTheme.bodyMedium!),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (people.length > 8)
                  Text('and ${people.length - 8} more', style: muted),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../services/app_info.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';
import '../../l10n/words.dart';

/// One page of the 3.0 tour.
typedef TourPage = ({IconData icon, String title, String text});

const tour30 = <TourPage>[
  (
    icon: Icons.celebration_outlined,
    title: 'Welcome to S&A Hub 3.0',
    text:
        'The biggest update yet: easier on a phone, quicker to load, and more '
        'of the office’s work in one place. Here are the highlights.',
  ),
  (
    icon: Icons.description_outlined,
    title: 'Tasks, reports and To-do',
    text:
        'Tasks can repeat every week or month, @mentions tell people, and a '
        'person’s week prints as a PDF. On a phone, swipe a card to approve '
        'or return it.',
  ),
  (
    icon: Icons.school_outlined,
    title: 'Applications and students',
    text:
        'Save the filters you use, see each institution’s timeline, and jump '
        'from an application to the student in Students. Reports has '
        'a Students tab.',
  ),
  (
    icon: Icons.search,
    title: 'Find anything',
    text:
        'Search (Ctrl K, or the search button) now finds students and Daily '
        'reports tasks too. Settings › Help has a short how-to for every page.',
  ),
  (
    icon: Icons.phone_android_outlined,
    title: 'Made for your phone',
    text:
        'Choose your bottom bar, pull down on any page for the latest, and a '
        'single line tells you when you are offline or a new version is out.',
  ),
];

/// The 3.0 tour: a few pages, then everything that changed if wanted.
/// Returns true when the person asked for the full list.
Future<bool> showTour(BuildContext context, {List<TourPage> pages = tour30}) =>
    showAppDialog<bool>(
      page: true,
      context: context,
      builder: (_) => _TourDialog(pages: pages),
    ).then((v) => v ?? false);

class _TourDialog extends StatefulWidget {
  const _TourDialog({required this.pages});
  final List<TourPage> pages;

  @override
  State<_TourDialog> createState() => _TourDialogState();
}

class _TourDialogState extends State<_TourDialog> {
  final _controller = PageController();
  int _page = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _go(int page) {
    _controller.animateToPage(
      page,
      duration: Motion.of(context, const Duration(milliseconds: 260)),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final last = _page == widget.pages.length - 1;
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return AppDialog(
      key: const ValueKey('tour'),
      contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
      content: SizedBox(
        width: 440,
        height: 260 * textScale.clamp(1.0, 2.0),
        child: Column(
          children: [
            Expanded(
              child: PageView(
                controller: _controller,
                onPageChanged: (p) => setState(() => _page = p),
                children: [
                  for (final (i, p) in widget.pages.indexed)
                    SingleChildScrollView(
                      key: ValueKey('tour-page-$i'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: c.accentSoft,
                              borderRadius: BorderRadius.circular(Dt.rMd),
                            ),
                            child: Icon(p.icon, color: c.accent, size: 28),
                          ),
                          const SizedBox(height: 16),
                          Text(p.title, style: theme.textTheme.titleLarge),
                          const SizedBox(height: 8),
                          Text(p.text, style: theme.textTheme.bodyLarge),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Semantics(
              label: 'Page ${_page + 1} of ${widget.pages.length}',
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < widget.pages.length; i++)
                    AnimatedContainer(
                      duration: Motion.of(
                        context,
                        const Duration(milliseconds: 200),
                      ),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: i == _page ? 18 : 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: i == _page ? c.accent : c.border,
                        borderRadius: BorderRadius.circular(Dt.rTag),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (last)
          TextButton(
            key: const ValueKey('tour-all'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Everything that changed'),
          )
        else
          TextButton(
            key: const ValueKey('tour-skip'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Skip'),
          ),
        if (_page > 0)
          TextButton(
            key: const ValueKey('tour-back'),
            onPressed: () => _go(_page - 1),
            child: const TrText('Back'),
          ),
        FilledButton(
          key: const ValueKey('tour-next'),
          onPressed: last
              ? () => Navigator.pop(context, false)
              : () => _go(_page + 1),
          child: Text(last ? 'Done' : 'Next'),
        ),
      ],
    );
  }
}

/// The tour belongs to the first 3.0 release (3.0.x), not later ones.
bool get hasTour => AppInfo.version.startsWith('3.0.');

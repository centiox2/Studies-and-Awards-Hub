import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../state/app_state.dart';
import '../l10n/words.dart';

/// Above the whole app while an admin previews a role: which one, what it
/// means, and the way back.
class RolePreviewBanner extends ConsumerWidget {
  const RolePreviewBanner({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(rolePreviewProvider);
    if (role == null) return child;
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final stop = FilledButton.tonalIcon(
      key: const ValueKey('role-preview-stop'),
      onPressed: () => ref.read(currentUserProvider.notifier).endPreview(),
      icon: const Icon(Icons.close, size: 16),
      label: const TrText('Stop preview'),
    );
    return Column(
      children: [
        Material(
          key: const ValueKey('role-preview-banner'),
          color: c.accent.withValues(alpha: 0.12),
          child: SafeArea(
            bottom: false,
            child: Container(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: c.accent.withValues(alpha: 0.35)),
                ),
              ),
              padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
              child: Row(
                children: [
                  Icon(Icons.visibility_outlined, size: 18, color: c.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: 'Previewing as ${role.name}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          if (!narrow)
                            const TextSpan(
                              text:
                                  ' · the pages, cards and buttons this role '
                                  'gets. Data and changes are still yours.',
                            ),
                        ],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: c.text,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  stop,
                ],
              ),
            ),
          ),
        ),
        Expanded(
          // The banner took the top inset.
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: child,
          ),
        ),
      ],
    );
  }
}

import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../l10n/words.dart';

/// "Draft restored · Discard": a quiet line over a form that was filled
/// from text kept on this device. Discard empties it.
class DraftRestoredLine extends StatelessWidget {
  const DraftRestoredLine({
    super.key,
    required this.onDiscard,
    this.keyPrefix = 'draft',
  });

  final VoidCallback onDiscard;

  /// Names its parts ('draft-restored', 'draft-discard').
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final small = theme.textTheme.bodySmall?.copyWith(
      color: c.textMuted,
      fontSize: 12.5,
    );
    return Row(
      key: ValueKey('$keyPrefix-restored'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.history_rounded, size: 14, color: c.textMuted),
        const SizedBox(width: 6),
        Flexible(child: TrText('Draft restored', style: small)),
        Text(' · ', style: small),
        InkWell(
          key: ValueKey('$keyPrefix-discard'),
          borderRadius: BorderRadius.circular(4),
          onTap: onDiscard,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
            child: TrText(
              'Discard',
              style: small?.copyWith(
                color: c.text,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.underline,
                decorationColor: c.textMuted,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

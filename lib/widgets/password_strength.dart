import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../services/password_check.dart';
import 'motion.dart';

/// Three bars and a word under a new password: how hard it is to guess.
/// Nothing until something is typed.
class PasswordStrengthLine extends StatelessWidget {
  const PasswordStrengthLine({
    super.key,
    required this.controller,
    this.about = const [],
  });

  final TextEditingController controller;

  /// The person's own names.
  final Iterable<String> about;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller,
    builder: (context, value, _) {
      if (value.text.isEmpty) return const SizedBox(width: double.infinity);
      final theme = Theme.of(context);
      final c = context.clarity;
      final strength = passwordStrength(value.text, about: about);
      final color = switch (strength) {
        PasswordStrength.weak => c.negativeFg,
        PasswordStrength.fair => c.warningFg,
        PasswordStrength.strong => c.positiveFg,
      };
      return Padding(
        key: const ValueKey('password-strength'),
        padding: const EdgeInsets.only(top: Dt.s8),
        child: Semantics(
          label: 'Password strength: ${strength.label}',
          excludeSemantics: true,
          child: Row(
            children: [
              for (final step in PasswordStrength.values)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: Dt.s4),
                    child: AnimatedContainer(
                      duration: Motion.of(
                        context,
                        const Duration(milliseconds: 150),
                      ),
                      height: 4,
                      decoration: BoxDecoration(
                        color: step.index <= strength.index
                            ? color
                            : c.neutralBg,
                        borderRadius: BorderRadius.circular(Dt.rSm),
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: Dt.s4),
              Text(
                strength.label,
                style: theme.textTheme.labelSmall?.copyWith(color: color),
              ),
            ],
          ),
        ),
      );
    },
  );
}

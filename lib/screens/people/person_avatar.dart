import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/profile_service.dart';

/// A person's round photo, or their initials on a soft tint when they
/// have none (or it's still being read). The photo is read once per
/// version and kept on the device, so lists don't read it again.
class PersonAvatar extends ConsumerWidget {
  const PersonAvatar({
    super.key,
    required this.userId,
    this.size = 32,
    this.name,
    this.photoVersion,
    this.onTap,
    this.tooltip,
  });

  final int userId;
  final double size;

  /// Their name, for the initials, when known here (otherwise from the
  /// team list).
  final String? name;

  /// The photo's version, when known here (otherwise from the team list).
  final int? photoVersion;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final person = ref.watch(staffPersonProvider(userId));
    final shownName = name ?? person?.fullName ?? '';
    final version = photoVersion ?? person?.photoVersion;
    final Uint8List? photo = version == null
        ? null
        : ref.watch(staffPhotoProvider((userId, version))).value;
    Widget avatar = PersonAvatarFace(
      name: shownName,
      seed: userId,
      size: size,
      photo: photo,
    );
    if (onTap != null) {
      avatar = Material(
        type: MaterialType.transparency,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('person-avatar-$userId'),
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: avatar,
        ),
      );
    }
    final tip = tooltip;
    return Semantics(
      label: shownName.isEmpty ? null : shownName,
      button: onTap != null,
      image: photo != null,
      child: tip == null ? avatar : Tooltip(message: tip, child: avatar),
    );
  }
}

/// The round face itself: [photo], or the initials of [name] on a tint
/// chosen by [seed] (the same person always gets the same one).
class PersonAvatarFace extends StatelessWidget {
  const PersonAvatarFace({
    super.key,
    required this.name,
    required this.size,
    this.seed = 0,
    this.photo,
  });

  final String name;
  final double size;
  final int seed;
  final Uint8List? photo;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final bytes = photo;
    if (bytes != null) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: c.borderSubtle),
          image: DecorationImage(
            image: MemoryImage(bytes),
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
          ),
        ),
      );
    }
    final tints = [c.accent, c.seriesNew, c.seriesExisting, c.seriesThird];
    final tint = tints[seed.abs() % tints.length];
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: tint.withValues(alpha: 0.14),
        border: Border.all(color: tint.withValues(alpha: 0.22)),
      ),
      child: Text(
        personInitials(name),
        maxLines: 1,
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          fontFamily: Dt.font,
          fontSize: size * 0.38,
          height: 1,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
          color: tint,
        ),
      ),
    );
  }
}

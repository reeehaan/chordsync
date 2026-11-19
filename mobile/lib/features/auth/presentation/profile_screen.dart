import 'package:flutter/material.dart';

import '../../../design_system/appearance_controller.dart';
import '../../../design_system/chordsync_design_system.dart';
import '../../../design_system/haptics.dart';
import '../application/auth_controller.dart';
import '../application/profile_controller.dart';
import '../data/user_profile.dart';
import 'edit_profile_sheet.dart';
import 'log_out_dialog.dart';

/// The Profile page: who is signed in, their guitar level and favourite
/// genres, the light/dark choice and Log out.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({
    super.key,
    required this.auth,
    this.profile,
    this.appearance,
  });

  final AuthController auth;
  final ProfileController? profile;
  final AppearanceController? appearance;

  Future<void> _logOut(BuildContext context) async {
    if (!await confirmLogOut(context) || !context.mounted) return;
    Navigator.of(context).pop();
    await auth.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final textTheme = base.textTheme;
    // Theme text styles carry no colour here, so give them the palette's.
    return Theme(
      data: base.copyWith(
        textTheme: textTheme.apply(
          bodyColor: ChordSyncColors.textPrimary,
          displayColor: ChordSyncColors.textPrimary,
        ),
      ),
      child: Scaffold(
        backgroundColor: ChordSyncColors.background,
        body: SafeArea(
          child: ListenableBuilder(
            listenable: Listenable.merge([auth, ?profile]),
            builder: (context, _) {
              final controller = profile;
              final details = controller?.profile;
              final email = auth.email ?? '';
              return ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                children: [
                  _TopBar(onBack: () => Navigator.of(context).maybePop()),
                  const SizedBox(height: 14),
                  _Header(
                    name: details?.name,
                    email: email,
                    level: details?.experience,
                    onEdit: controller == null
                        ? null
                        : () => showEditProfileSheet(context, controller),
                  ),
                  const SizedBox(height: 16),
                  _SectionLabel('About you'),
                  if (controller != null &&
                      controller.status == ProfileStatus.failed &&
                      details == null)
                    _Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "Couldn't load your profile just now.",
                              style: textTheme.bodyMedium,
                            ),
                            TextButton(
                              onPressed: controller.sync,
                              child: const Text('Try again'),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    _AboutCard(
                      details: details,
                      onEdit:
                          controller == null ||
                              controller.status == ProfileStatus.loading
                          ? null
                          : () => showEditProfileSheet(context, controller),
                    ),
                  if (appearance case final appearance?) ...[
                    const SizedBox(height: 16),
                    _SectionLabel('Appearance'),
                    _AppearancePicker(appearance: appearance),
                  ],
                  const SizedBox(height: 16),
                  _SectionLabel('Account'),
                  _Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.mail_outline,
                            color: ChordSyncColors.textSecondary,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Signed in as',
                                  style: textTheme.bodySmall?.copyWith(
                                    color: ChordSyncColors.textSecondary,
                                  ),
                                ),
                                Text(
                                  email,
                                  style: textTheme.bodyMedium?.copyWith(
                                    fontSize: 16,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    key: const ValueKey('logOutButton'),
                    onPressed: () => _logOut(context),
                    icon: const Icon(Icons.logout),
                    label: const Text('Log out'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(54),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      foregroundColor: ChordSyncColors.brand,
                      side: BorderSide(color: ChordSyncColors.brand),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Tooltip(
              message: 'Back',
              child: Material(
                color: ChordSyncColors.surface,
                shape: CircleBorder(
                  side: BorderSide(color: ChordSyncColors.cardEdge),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onBack,
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: Icon(
                      Icons.arrow_back,
                      color: ChordSyncColors.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Semantics(
            header: true,
            child: Text(
              'Profile',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.name,
    required this.email,
    required this.level,
    required this.onEdit,
  });

  final String? name;
  final String email;
  final GuitarExperience? level;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final shown = (name == null || name!.trim().isEmpty)
        ? email.split('@').first
        : name!.trim();
    final initial = shown.isEmpty ? '♪' : shown[0].toUpperCase();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 88,
          height: 88,
          child: Stack(
            children: [
              Container(
                width: 88,
                height: 88,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: ChordSyncColors.surfaceAlt,
                  border: Border.all(color: ChordSyncColors.cardEdge),
                ),
                child: Text(
                  initial,
                  style: TextStyle(
                    fontFamily: ChordSyncTypography.displayFamily,
                    fontWeight: FontWeight.w700,
                    fontSize: 38,
                    color: ChordSyncColors.brand,
                  ),
                ),
              ),
              if (onEdit != null)
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Semantics(
                    button: true,
                    label: 'Edit profile photo and details',
                    child: GestureDetector(
                      onTap: onEdit,
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: ChordSyncColors.dark
                              ? ChordSyncColors.background
                              : ChordSyncColors.brandDark,
                          border: Border.all(
                            color: ChordSyncColors.background,
                            width: 2,
                          ),
                        ),
                        child: Icon(
                          Icons.edit,
                          size: 13,
                          color: ChordSyncColors.dark
                              ? ChordSyncColors.textPrimary
                              : Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                shown,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textTheme.headlineMedium?.copyWith(
                  fontFamily: ChordSyncTypography.displayFamily,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                email,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodyMedium?.copyWith(
                  color: ChordSyncColors.textSecondary,
                ),
              ),
              if (level != null) ...[
                const SizedBox(height: 8),
                _Pill(icon: Icons.graphic_eq, label: level!.title, small: true),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, this.icon, this.small = false});

  final String label;
  final IconData? icon;
  final bool small;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: small ? 10 : 16,
        vertical: small ? 5 : 9,
      ),
      decoration: BoxDecoration(
        color: ChordSyncColors.surfaceAlt,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: ChordSyncColors.brand),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: ChordSyncColors.brand,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        text,
        style: Theme.of(
          context,
        ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: ChordSyncColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: ChordSyncColors.cardEdge),
      ),
      child: child,
    );
  }
}

class _AboutCard extends StatelessWidget {
  const _AboutCard({required this.details, required this.onEdit});

  final UserProfile? details;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final profile = details;
    final divider = Divider(height: 1, color: ChordSyncColors.border);
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (profile != null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Guitar level',
                          style: textTheme.bodySmall?.copyWith(
                            color: ChordSyncColors.textSecondary,
                          ),
                        ),
                      ),
                      Text(
                        'Level ${profile.experience.index + 1} of '
                        '${GuitarExperience.values.length}',
                        style: textTheme.bodySmall?.copyWith(
                          color: ChordSyncColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    profile.experience.title,
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      for (final level in GuitarExperience.values) ...[
                        if (level.index > 0) const SizedBox(width: 6),
                        Expanded(
                          child: Container(
                            height: 5,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(3),
                              color: level.index <= profile.experience.index
                                  ? ChordSyncColors.brand
                                  : ChordSyncColors.border,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            divider,
            if (profile.genres.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'You enjoy',
                      style: textTheme.bodySmall?.copyWith(
                        color: ChordSyncColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final genre in profile.genres) _Pill(label: genre),
                      ],
                    ),
                  ],
                ),
              ),
              divider,
            ],
          ],
          InkWell(
            key: const ValueKey('editProfileRow'),
            onTap: onEdit == null
                ? null
                : () {
                    Haptics.selection();
                    onEdit!();
                  },
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(18),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: ChordSyncColors.surfaceAlt,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.edit_outlined,
                      size: 20,
                      color: ChordSyncColors.brand,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      profile == null ? 'Add your details' : 'Edit profile',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right,
                    color: ChordSyncColors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AppearancePicker extends StatelessWidget {
  const _AppearancePicker({required this.appearance});

  final AppearanceController appearance;

  static const _icons = {
    Appearance.system: Icons.brightness_auto,
    Appearance.light: Icons.light_mode_outlined,
    Appearance.dark: Icons.dark_mode_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: appearance,
      builder: (context, _) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              decoration: BoxDecoration(
                color: ChordSyncColors.surface,
                borderRadius: BorderRadius.circular(30),
                border: Border.all(color: ChordSyncColors.cardEdge),
              ),
              child: Row(
                children: [
                  for (final choice in Appearance.values)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: appearance.appearance == choice,
                        label: choice.label,
                        child: ExcludeSemantics(
                          child: GestureDetector(
                            key: ValueKey('appearance-${choice.name}'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              Haptics.selection();
                              appearance.select(choice);
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              height: 48,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(30),
                                color: appearance.appearance == choice
                                    ? ChordSyncColors.surfaceAlt
                                    : Colors.transparent,
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    _icons[choice],
                                    size: 20,
                                    color: appearance.appearance == choice
                                        ? ChordSyncColors.brand
                                        : ChordSyncColors.textSecondary,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    choice.label,
                                    style: textTheme.labelLarge?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: appearance.appearance == choice
                                          ? ChordSyncColors.brand
                                          : ChordSyncColors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              "Auto follows your phone's light or dark setting.",
              style: textTheme.bodySmall?.copyWith(
                color: ChordSyncColors.textSecondary,
              ),
            ),
          ],
        );
      },
    );
  }
}

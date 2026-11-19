import 'package:flutter/material.dart';

import '../../../design_system/appearance_controller.dart';
import '../../../design_system/chordsync_design_system.dart';
import '../../../design_system/haptics.dart';
import '../application/auth_controller.dart';
import '../application/profile_controller.dart';
import 'profile_screen.dart';

/// The round button in the Home header, showing the person's initial. It opens
/// the Profile page: who is signed in, their details, appearance and Log out.
class AccountButton extends StatelessWidget {
  const AccountButton({
    super.key,
    required this.auth,
    this.profile,
    this.appearance,
  });

  final AuthController auth;

  /// The person's profile, shown on the Profile page when there is one.
  final ProfileController? profile;

  /// The light/dark choice, offered on the Profile page when given.
  final AppearanceController? appearance;

  String _initial() {
    final name = profile?.profile?.name.trim() ?? '';
    final source = name.isNotEmpty ? name : (auth.email ?? '');
    return source.isEmpty ? '♪' : source[0].toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([auth, ?profile]),
      builder: (context, _) => Tooltip(
        message: 'Account',
        child: Semantics(
          button: true,
          label: 'Account',
          child: ExcludeSemantics(
            child: Material(
              color: ChordSyncColors.surfaceAlt,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () {
                  Haptics.selection();
                  Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => ProfileScreen(
                        auth: auth,
                        profile: profile,
                        appearance: appearance,
                      ),
                    ),
                  );
                },
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Center(
                    child: Text(
                      _initial(),
                      style: TextStyle(
                        fontFamily: ChordSyncTypography.displayFamily,
                        fontWeight: FontWeight.w700,
                        fontSize: 20,
                        color: ChordSyncColors.brand,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

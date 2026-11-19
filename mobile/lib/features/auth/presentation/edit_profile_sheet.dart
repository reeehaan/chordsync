import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../design_system/chordsync_design_system.dart';
import '../../../design_system/haptics.dart';
import '../application/profile_controller.dart';
import '../data/profile_api.dart';
import '../data/user_profile.dart';

/// Opens the "Edit profile" sheet for [controller]'s profile.
Future<void> showEditProfileSheet(
  BuildContext context,
  ProfileController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    backgroundColor: ChordSyncColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => EditProfileSheet(controller: controller),
  );
}

/// Name, birth year, guitar level and favourite genres, saved together.
class EditProfileSheet extends StatefulWidget {
  const EditProfileSheet({super.key, required this.controller});

  final ProfileController controller;

  @override
  State<EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends State<EditProfileSheet> {
  late final TextEditingController _name;
  late final TextEditingController _year;
  late GuitarExperience _experience;
  late final Set<String> _genres;
  String? _problem;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final current = widget.controller.profile;
    _name = TextEditingController(text: current?.name ?? '');
    _year = TextEditingController(text: current?.birthYear.toString() ?? '');
    _experience = current?.experience ?? GuitarExperience.beginner;
    _genres = {...?current?.genres};
  }

  @override
  void dispose() {
    _name.dispose();
    _year.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final year = int.tryParse(_year.text.trim());
    final latest = DateTime.now().year - UserProfile.minimumAge;
    if (name.isEmpty) {
      setState(() => _problem = 'Tell us your name.');
      return;
    }
    if (year == null || year < 1900 || year > latest) {
      setState(() => _problem = 'Enter the year you were born, like 2004.');
      return;
    }
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      await widget.controller.save(
        UserProfile(
          name: name,
          birthYear: year,
          genres: [
            for (final genre in musicGenres)
              if (_genres.contains(genre)) genre,
          ],
          experience: _experience,
        ),
      );
      if (mounted) Navigator.of(context).pop();
    } on ProfileApiException {
      if (mounted) {
        setState(() {
          _saving = false;
          _problem =
              "Couldn't save just now. Check your connection and try again.";
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme.apply(
      bodyColor: ChordSyncColors.textPrimary,
      displayColor: ChordSyncColors.textPrimary,
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Edit profile',
                          style: textTheme.headlineMedium?.copyWith(
                            fontFamily: ChordSyncTypography.displayFamily,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton.filledTonal(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        style: IconButton.styleFrom(
                          backgroundColor: ChordSyncColors.surfaceAlt,
                          foregroundColor: ChordSyncColors.textPrimary,
                        ),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _FieldLabel('Full name'),
                  TextField(
                    controller: _name,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    style: TextStyle(color: ChordSyncColors.textPrimary),
                    decoration: _fieldDecoration(),
                  ),
                  const SizedBox(height: 20),
                  _FieldLabel('Birth year'),
                  TextField(
                    controller: _year,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(4),
                    ],
                    style: TextStyle(color: ChordSyncColors.textPrimary),
                    decoration: _fieldDecoration(),
                  ),
                  const SizedBox(height: 22),
                  _FieldLabel('Guitar level'),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final level in GuitarExperience.values)
                        _PickChip(
                          label: level.title,
                          selected: _experience == level,
                          onTap: () => setState(() => _experience = level),
                        ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  _FieldLabel('Favourite genres'),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final genre in musicGenres)
                        _PickChip(
                          label: genre,
                          selected: _genres.contains(genre),
                          onTap: () => setState(
                            () => _genres.contains(genre)
                                ? _genres.remove(genre)
                                : _genres.add(genre),
                          ),
                        ),
                    ],
                  ),
                  if (_problem != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      _problem!,
                      style: textTheme.bodyMedium?.copyWith(
                        color: ChordSyncColors.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                  backgroundColor: ChordSyncColors.dark
                      ? ChordSyncColors.brand
                      : ChordSyncColors.brandDark,
                  foregroundColor: ChordSyncColors.dark
                      ? ChordSyncColors.background
                      : const Color(0xFFF5E1D2),
                ),
                child: Text(_saving ? 'Saving…' : 'Save changes'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _fieldDecoration() {
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: color),
    );
    return InputDecoration(
      filled: true,
      fillColor: ChordSyncColors.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
      enabledBorder: border(ChordSyncColors.border),
      focusedBorder: border(ChordSyncColors.brand),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: ChordSyncColors.textPrimary,
        ),
      ),
    );
  }
}

/// A rounded choice: filled in the brand colour when picked, outlined when not.
class _PickChip extends StatelessWidget {
  const _PickChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final onBrand = ChordSyncColors.dark
        ? ChordSyncColors.background
        : Colors.white;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            Haptics.selection();
            onTap();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
            decoration: BoxDecoration(
              color: selected ? ChordSyncColors.brand : ChordSyncColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected
                    ? ChordSyncColors.brand
                    : ChordSyncColors.border,
              ),
            ),
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w600,
                color: selected ? onBrand : ChordSyncColors.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

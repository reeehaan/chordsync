import 'package:chordsync/design_system/haptics.dart';
import 'package:chordsync/features/tuner/presentation/all_tuned_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => Haptics.enabled = false);

  /// Opens the dialog from a button and records what was chosen.
  Future<List<AllTunedChoice>> open(
    WidgetTester tester, {
    bool reduceMotion = false,
  }) async {
    final choices = <AllTunedChoice>[];
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  choices.add(await showAllTunedDialog(context)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return choices;
  }

  testWidgets('celebrates and lists every string', (tester) async {
    await open(tester);
    expect(find.text('All strings in tune'), findsOneWidget);
    expect(
      find.text("Your guitar sounds great. Let's start practising."),
      findsOneWidget,
    );
    for (final note in ['A', 'D', 'G', 'B']) {
      expect(find.text(note), findsOneWidget);
    }
    expect(find.text('E'), findsNWidgets(2));
  });

  testWidgets('"Start practising" answers practise', (tester) async {
    final choices = await open(tester);
    await tester.tap(find.text('Start practising'));
    await tester.pumpAndSettle();
    expect(choices, [AllTunedChoice.practise]);
    expect(find.text('All strings in tune'), findsNothing);
  });

  testWidgets('"Tune again" answers tune again', (tester) async {
    final choices = await open(tester);
    await tester.tap(find.text('Tune again'));
    await tester.pumpAndSettle();
    expect(choices, [AllTunedChoice.tuneAgain]);
  });

  testWidgets('with Reduce Motion it appears at once', (tester) async {
    await open(tester, reduceMotion: true);
    expect(find.text('Start practising'), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });
}

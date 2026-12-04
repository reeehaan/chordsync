import 'package:chordsync/design_system/haptics.dart';
import 'package:chordsync/features/tuner/domain/tuning.dart';
import 'package:chordsync/features/tuner/presentation/tuner_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fake_mic_input.dart';

void main() {
  setUp(() => Haptics.enabled = false);

  Widget host(FakeMicInput mic, {required bool active}) => MaterialApp(
    home: Scaffold(
      body: TunerTab(active: active, mic: mic),
    ),
  );

  testWidgets('the mic stays off until the person taps to tune', (
    tester,
  ) async {
    final mic = FakeMicInput();
    await tester.pumpWidget(host(mic, active: true));
    expect(mic.permissionRequests, 0);

    await tester.tap(find.text('Tap to tune'));
    await tester.pump();
    expect(mic.running, isTrue);
    expect(find.text('Listening… play a string'), findsOneWidget);
  });

  testWidgets('leaving the tab turns the mic off; coming back resumes', (
    tester,
  ) async {
    final mic = FakeMicInput();
    await tester.pumpWidget(host(mic, active: true));
    await tester.tap(find.text('Tap to tune'));
    await tester.pump();

    await tester.pumpWidget(host(mic, active: false));
    await tester.pump();
    expect(mic.stops, 1);
    expect(mic.running, isFalse);

    await tester.pumpWidget(host(mic, active: true));
    await tester.pump();
    expect(mic.running, isTrue);
  });

  testWidgets('picking a string starts listening for it', (tester) async {
    final mic = FakeMicInput();
    await tester.pumpWidget(host(mic, active: true));
    await tester.tap(find.bySemanticsLabel('A string'));
    await tester.pump();
    expect(mic.running, isTrue);
    expect(find.text('Play the A string'), findsOneWidget);
  });

  testWidgets('a refused mic says how to turn it on', (tester) async {
    final mic = FakeMicInput(grant: false);
    await tester.pumpWidget(host(mic, active: true));
    await tester.tap(find.text('Tap to tune'));
    await tester.pump();
    expect(find.text('Allow mic in Settings'), findsOneWidget);
  });

  testWidgets('the app going to the background turns the mic off', (
    tester,
  ) async {
    final mic = FakeMicInput();
    await tester.pumpWidget(host(mic, active: true));
    await tester.tap(find.text('Tap to tune'));
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(mic.running, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(mic.running, isTrue);
  });

  testWidgets('no stop button until the mic is on', (tester) async {
    final mic = FakeMicInput();
    await tester.pumpWidget(host(mic, active: true));
    expect(find.text('Stop tuning'), findsNothing);

    await tester.tap(find.text('Tap to tune'));
    await tester.pumpAndSettle();
    expect(find.text('Stop tuning'), findsOneWidget);
  });

  testWidgets('stopping turns the mic off and goes back to tap to tune', (
    tester,
  ) async {
    final mic = FakeMicInput();
    await tester.pumpWidget(host(mic, active: true));
    await tester.tap(find.bySemanticsLabel('A string'));
    await tester.pumpAndSettle();
    expect(find.text('Play the A string'), findsOneWidget);

    await tester.tap(find.text('Stop tuning'));
    await tester.pumpAndSettle();
    expect(mic.running, isFalse);
    expect(mic.stops, 1);
    expect(find.text('Play the A string'), findsNothing);
    expect(find.text('Tap to tune'), findsOneWidget);
    expect(find.text('Stop tuning'), findsNothing);
  });

  testWidgets('a stopped tuner stays off when leaving and coming back', (
    tester,
  ) async {
    final mic = FakeMicInput();
    await tester.pumpWidget(host(mic, active: true));
    await tester.tap(find.text('Tap to tune'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop tuning'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(host(mic, active: false));
    await tester.pumpWidget(host(mic, active: true));
    await tester.pumpAndSettle();
    expect(mic.running, isFalse);
    expect(mic.starts, 1);
  });

  group('when every string is in tune', () {
    late FakeMicInput mic;
    late DateTime now;
    late int practised;

    Widget tab({bool active = true}) => MaterialApp(
      home: Scaffold(
        body: TunerTab(
          active: active,
          mic: mic,
          clock: () => now,
          onPractise: () => practised++,
        ),
      ),
    );

    /// Starts the tuner and holds each string in tune long enough to count.
    Future<void> tuneAll(WidgetTester tester) async {
      await tester.tap(find.text('Tap to tune'));
      await tester.pump();
      for (final string in GuitarString.values) {
        for (var i = 0; i < 15; i++) {
          now = now.add(const Duration(milliseconds: 50));
          mic.play(string.frequency);
          await tester.pump();
        }
      }
    }

    setUp(() {
      mic = FakeMicInput();
      now = DateTime(2026);
      practised = 0;
    });

    testWidgets('the mic turns off and the dialog appears', (tester) async {
      await tester.pumpWidget(tab());
      await tuneAll(tester);
      expect(find.text('All strings in tune'), findsNothing);

      await tester.pump(TunerTab.celebrateAfter);
      await tester.pumpAndSettle();
      expect(mic.running, isFalse);
      expect(find.text('All strings in tune'), findsOneWidget);
    });

    testWidgets('"Start practising" goes home and starts afresh', (
      tester,
    ) async {
      await tester.pumpWidget(tab());
      await tuneAll(tester);
      await tester.pump(TunerTab.celebrateAfter);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Start practising'));
      await tester.pumpAndSettle();
      expect(practised, 1);
      expect(find.text('All strings in tune'), findsNothing);
      expect(find.text('Tap to tune'), findsOneWidget);
      expect(find.bySemanticsLabel('A string, in tune'), findsNothing);
    });

    testWidgets('"Tune again" stays on the tuner, fresh', (tester) async {
      await tester.pumpWidget(tab());
      await tuneAll(tester);
      await tester.pump(TunerTab.celebrateAfter);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Tune again'));
      await tester.pumpAndSettle();
      expect(practised, 0);
      expect(mic.running, isFalse);
      expect(find.text('Tap to tune'), findsOneWidget);
    });

    testWidgets('leaving before the dialog shows it on return', (tester) async {
      await tester.pumpWidget(tab());
      await tuneAll(tester);
      await tester.pumpWidget(tab(active: false));
      await tester.pump(TunerTab.celebrateAfter);
      await tester.pumpAndSettle();
      expect(find.text('All strings in tune'), findsNothing);

      await tester.pumpWidget(tab());
      await tester.pumpAndSettle();
      expect(find.text('All strings in tune'), findsOneWidget);
    });

    testWidgets('stopping part way keeps the strings already tuned', (
      tester,
    ) async {
      await tester.pumpWidget(tab());
      await tester.tap(find.text('Tap to tune'));
      await tester.pump();
      for (var i = 0; i < 15; i++) {
        now = now.add(const Duration(milliseconds: 50));
        mic.play(GuitarString.a.frequency);
        await tester.pump();
      }
      await tester.tap(find.text('Stop tuning'));
      await tester.pumpAndSettle();
      expect(mic.running, isFalse);
      expect(find.bySemanticsLabel('A string, in tune'), findsOneWidget);
    });
  });
}

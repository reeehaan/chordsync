import 'dart:ui';

import 'package:chordsync/design_system/haptics.dart';
import 'package:chordsync/features/practice_timeline/presentation/vocal_level_control.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => Haptics.enabled = false);

  late double level;
  late List<double> ends;

  Widget host() => MaterialApp(
    home: Scaffold(
      body: StatefulBuilder(
        builder: (context, setState) => Stack(
          children: [
            const Positioned.fill(child: Text('lyrics')),
            Positioned(
              right: 40,
              bottom: 12,
              child: VocalLevelControl(
                level: level,
                onChanged: (v) => setState(() => level = v),
                onChangeEnd: ends.add,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  final control = find.byKey(const ValueKey('vocalLevelControl'));

  setUp(() {
    level = 1;
    ends = [];
  });

  testWidgets('starts as a small mic button', (tester) async {
    await tester.pumpWidget(host());
    expect(tester.getSize(control), const Size(44, 44));
    expect(find.byKey(const ValueKey('vocalMicIcon')), findsOneWidget);
    expect(find.text('100%'), findsNothing);
  });

  testWidgets('a tap grows it into the tall bar', (tester) async {
    await tester.pumpWidget(host());
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(tester.getSize(control), const Size(56, 168));
    expect(find.text('100%'), findsOneWidget);
  });

  testWidgets('dragging down lowers the vocals, live', (tester) async {
    await tester.pumpWidget(host());
    await tester.tap(control);
    await tester.pumpAndSettle();

    final top = tester.getTopLeft(control);
    final gesture = await tester.startGesture(top + const Offset(28, 10));
    await gesture.moveBy(const Offset(0, 60));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump();
    expect(level, closeTo(1 - 110 / 168, 0.02));
    expect(find.text('${(level * 100).round()}%'), findsOneWidget);

    await gesture.moveBy(const Offset(0, 200));
    await gesture.up();
    await tester.pump();
    expect(level, 0);
    expect(find.byKey(const ValueKey('vocalMicSlash')), findsOneWidget);
  });

  testWidgets('a tap on the bar jumps to that level', (tester) async {
    await tester.pumpWidget(host());
    await tester.tap(control);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getTopLeft(control) + const Offset(28, 84));
    await tester.pump();
    expect(level, closeTo(0.5, 0.01));
  });

  testWidgets('a tap outside folds it and reports the new level', (
    tester,
  ) async {
    await tester.pumpWidget(host());
    await tester.tap(control);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getTopLeft(control) + const Offset(28, 84));
    await tester.pump();

    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(tester.getSize(control), const Size(44, 44));
    expect(ends, [closeTo(0.5, 0.01)]);
  });

  testWidgets('folding without a change reports nothing', (tester) async {
    await tester.pumpWidget(host());
    await tester.tap(control);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(ends, isEmpty);
  });

  testWidgets('screen readers can step it up and down', (tester) async {
    final semantics = tester.ensureSemantics();
    level = 0.5;
    await tester.pumpWidget(host());
    await tester.tap(control);
    await tester.pumpAndSettle();
    final finder = find.bySemanticsLabel('Vocal volume');
    expect(tester.getSemantics(finder).value, '50%');
    tester.semantics.performAction(
      find.semantics.byLabel('Vocal volume'),
      SemanticsAction.increase,
    );
    await tester.pump();
    expect(level, closeTo(0.6, 0.001));
    semantics.dispose();
  });
}

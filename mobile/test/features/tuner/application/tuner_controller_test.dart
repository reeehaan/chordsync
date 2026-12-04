import 'package:chordsync/features/tuner/application/tuner_controller.dart';
import 'package:chordsync/features/tuner/domain/tuning.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fake_mic_input.dart';

void main() {
  late FakeMicInput mic;
  late DateTime now;
  late List<GuitarString> tuned;
  late TunerController controller;

  setUp(() {
    mic = FakeMicInput();
    now = DateTime(2026);
    tuned = [];
    controller = TunerController(
      mic: mic,
      clock: () => now,
      onStringTuned: tuned.add,
    );
  });

  tearDown(() => controller.dispose());

  /// Plays [frequency] for [frames] windows, 50 ms apart.
  Future<void> play(double frequency, {int frames = 1}) async {
    for (var i = 0; i < frames; i++) {
      now = now.add(const Duration(milliseconds: 50));
      mic.play(frequency);
      await pumpEventQueue();
    }
  }

  test('starting asks for the mic and listens', () async {
    await controller.start();
    expect(mic.permissionRequests, 1);
    expect(controller.listening, isTrue);
    expect(controller.reading, isNull);
  });

  test('an open A in tune reads A, in tune', () async {
    await controller.start();
    await play(110);
    expect(controller.reading!.string, GuitarString.a);
    expect(controller.reading!.inTune, isTrue);
  });

  test('a slack A reads flat', () async {
    await controller.start();
    await play(107);
    expect(controller.reading!.string, GuitarString.a);
    expect(controller.reading!.cents, closeTo(-48, 2));
  });

  test('a picked string is measured against that string', () async {
    await controller.start();
    controller.selectString(GuitarString.d);
    await play(140);
    expect(controller.reading!.string, GuitarString.d);
    expect(controller.reading!.cents, lessThan(-50));
  });

  test('quiet room noise is ignored', () async {
    await controller.start();
    now = now.add(const Duration(milliseconds: 50));
    mic.play(110, amplitude: 0.001);
    await pumpEventQueue();
    expect(controller.reading, isNull);
  });

  test('holding a string in tune ticks it off once', () async {
    await controller.start();
    await play(110, frames: 15);
    expect(controller.tunedStrings, {GuitarString.a});
    expect(tuned, [GuitarString.a]);
  });

  test('the reading clears after the note fades', () async {
    await controller.start();
    await play(110);
    now = now.add(const Duration(seconds: 2));
    mic.silence();
    await pumpEventQueue();
    expect(controller.reading, isNull);
  });

  test('stopping turns the mic off and clears the reading', () async {
    await controller.start();
    await play(110);
    await controller.stop();
    expect(mic.running, isFalse);
    expect(controller.listening, isFalse);
    expect(controller.reading, isNull);
  });

  test('a refused mic is reported and nothing starts', () async {
    mic.grant = false;
    await controller.start();
    expect(controller.permissionDenied, isTrue);
    expect(controller.listening, isFalse);
    expect(mic.starts, 0);
  });

  test('a stop during the permission prompt wins', () async {
    final starting = controller.start();
    await controller.stop();
    await starting;
    expect(mic.starts, 0);
    expect(controller.listening, isFalse);
  });

  test('switching to electric listens to quieter notes', () async {
    controller.setInstrument(TunerInstrument.electric);
    await controller.start();
    now = now.add(const Duration(milliseconds: 50));
    mic.play(110, amplitude: 0.01);
    await pumpEventQueue();
    expect(controller.reading?.string, GuitarString.a);
  });

  test('all six strings held in tune counts as all tuned', () async {
    await controller.start();
    for (final string in GuitarString.values) {
      expect(controller.allTuned, isFalse);
      await play(string.frequency, frames: 15);
    }
    expect(controller.allTuned, isTrue);
    expect(tuned, GuitarString.values);
  });

  test('resetting starts a fresh round', () async {
    await controller.start();
    controller.selectString(GuitarString.a);
    await play(110, frames: 15);
    controller.resetTuned();
    expect(controller.tunedStrings, isEmpty);
    expect(controller.selectedString, isNull);
    expect(controller.reading, isNull);
    await play(110, frames: 15);
    expect(tuned, [GuitarString.a, GuitarString.a], reason: 'ticks again');
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyprhand_mobile/data/pad.dart';
import 'package:hyprhand_mobile/data/pad_prefs.dart';

void main() {
  group('stick feel', () {
    const linear = StickFeel(deadzone: .1, curve: 1, fullDiagonals: false);

    test('the dead zone reads as centred, the rim as full', () {
      expect(linear.apply(.05, 0), (0, 0));
      expect(linear.apply(1, 0), (32767, 0));
      expect(linear.apply(0, -1), (0, -32767));
    });

    test('past the dead zone the throw starts from 0', () {
      // Halfway between the dead zone and the rim is half a stick.
      expect(linear.apply(.55, 0), (16384, 0));
    });

    test('a curve gives finer control near the centre', () {
      const precise = StickFeel(deadzone: .1, curve: 2, fullDiagonals: false);
      expect(precise.apply(.55, 0), (8192, 0));
      expect(precise.apply(1, 0), (32767, 0));
    });

    test('full diagonals reach the corner like a real pad', () {
      const d = .70710678;
      expect(
        const StickFeel(
          deadzone: 0,
          curve: 1,
          fullDiagonals: false,
        ).apply(d, d),
        (23170, 23170),
      );
      expect(const StickFeel(deadzone: 0, curve: 1).apply(d, -d), (
        32767,
        -32767,
      ));
    });
  });

  test('triggers ride with the buttons but go on the wire as 255', () {
    final sent = <Map<String, Object?>>[];
    final pad = PadController((f) {
      sent.add((jsonDecode(f) as Map).cast());
      return true;
    });
    pad.hold(#finger, PadBit.a | PadBit.lt);
    expect(sent.last, containsPair('b', PadBit.a));
    expect(sent.last, containsPair('lt', 255));
    // A second source on the same input keeps it held.
    pad.hold(#macro, PadBit.lt);
    pad.hold(#finger, 0);
    expect(sent.last['lt'], 255);
    expect(sent.last['b'], 0);
    pad.hold(#macro, 0);
    expect(sent.last['lt'], 0);
    pad.dispose();
  });

  test('prefs survive a round trip and junk falls back to defaults', () {
    final custom = PadPrefs(
      layouts: {
        PadPrefs.standardName: PadLayout.standard,
        'Racing': PadLayout.standard
            .place(PadControl.leftStick, const Placement(.2, .6, .6, .6))
            .hide(PadControl.guide, true),
      },
      current: 'Racing',
      feel: const StickFeel(deadzone: .15, curve: 2.2, floating: true),
      rumble: .5,
      volumeUp: const PadMacro(mode: MacroMode.hold, holdBits: PadBit.a),
      volumeDown: const PadMacro(
        mode: MacroMode.sequence,
        steps: [MacroStep(PadBit.b, 100), MacroStep(0, 50)],
      ),
    );
    final back = PadPrefs.fromJson(jsonDecode(jsonEncode(custom.toJson())));
    expect(back, custom);

    final junk = PadPrefs.fromJson({
      'current': 'Gone',
      'layouts': {'X': 'nope'},
      'rumble': 'loud',
      'up': {'mode': 'warp', 'steps': 'no'},
    });
    expect(junk.current, PadPrefs.standardName);
    expect(junk.layouts['X'], PadLayout.standard);
    expect(junk.rumble, 1);
    expect(junk.volumeUp, const PadMacro());
  });
}

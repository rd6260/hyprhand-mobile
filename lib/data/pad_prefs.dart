import 'dart:math' as math;

import 'package:equatable/equatable.dart';

import 'models.dart';
import 'pad.dart';

/// The controls a layout places, in drawing order.
enum PadControl {
  lt('LT'),
  lb('LB'),
  rb('RB'),
  rt('RT'),
  leftStick('Left stick'),
  dpad('D-pad'),
  face('A B X Y'),
  rightStick('Right stick'),
  back('Back'),
  guide('Guide'),
  start('Start'),
  ls('LS'),
  rs('RS');

  const PadControl(this.label);
  final String label;

  /// Round and square controls keep their shape when resized.
  bool get square => switch (this) {
    lt || lb || rb || rt => false,
    _ => true,
  };
}

/// Where a control sits: its centre as fractions of the pad's width and
/// height, and its size as fractions of the pad's height, so a layout keeps
/// its proportions on any screen.
class Placement extends Equatable {
  const Placement(this.cx, this.cy, this.w, this.h);
  final double cx, cy, w, h;

  Placement moved(double cx, double cy) => Placement(cx, cy, w, h);
  Placement scaled(double k) => Placement(cx, cy, w * k, h * k);

  Json toJson() => {'x': cx, 'y': cy, 'w': w, 'h': h};
  static Placement? fromJson(Object? v) {
    if (v is! Map) return null;
    final n = [
      for (final k in ['x', 'y', 'w', 'h']) v[k],
    ];
    if (n.any((x) => x is! num)) return null;
    final [x, y, w, h] = [for (final e in n) (e as num).toDouble()];
    return Placement(x, y, w.clamp(.04, 1.2), h.clamp(.04, 1.2));
  }

  @override
  List<Object?> get props => [cx, cy, w, h];
}

class PadLayout extends Equatable {
  const PadLayout({required this.places, this.hidden = const {}});
  final Map<PadControl, Placement> places;
  final Set<PadControl> hidden;

  static const standard = PadLayout(
    places: {
      PadControl.lt: Placement(.094, .06, .43, .12),
      PadControl.lb: Placement(.29, .06, .43, .12),
      PadControl.rb: Placement(.71, .06, .43, .12),
      PadControl.rt: Placement(.906, .06, .43, .12),
      PadControl.leftStick: Placement(.127, .405, .52, .52),
      PadControl.dpad: Placement(.285, .73, .40, .40),
      PadControl.face: Placement(.873, .405, .52, .52),
      PadControl.rightStick: Placement(.715, .80, .40, .40),
      PadControl.back: Placement(.43, .51, .117, .117),
      PadControl.guide: Placement(.5, .51, .138, .138),
      PadControl.start: Placement(.57, .51, .117, .117),
      PadControl.ls: Placement(.464, .668, .107, .107),
      PadControl.rs: Placement(.536, .668, .107, .107),
    },
  );

  Placement of(PadControl c) => places[c] ?? standard.places[c]!;

  PadLayout place(PadControl c, Placement p) =>
      PadLayout(places: {...places, c: p}, hidden: hidden);
  PadLayout hide(PadControl c, bool hide) => PadLayout(
    places: places,
    hidden: hide ? {...hidden, c} : ({...hidden}..remove(c)),
  );

  Json toJson() => {
    'places': {for (final e in places.entries) e.key.name: e.value.toJson()},
    'hidden': [for (final c in hidden) c.name],
  };
  factory PadLayout.fromJson(Object? v) {
    if (v is! Map) return standard;
    final places = v['places'] is Map ? v['places'] as Map : const {};
    return PadLayout(
      places: {
        for (final c in PadControl.values)
          c: Placement.fromJson(places[c.name]) ?? standard.places[c]!,
      },
      hidden: {
        for (final n in v['hidden'] is List ? v['hidden'] as List : const [])
          ?PadControl.values.where((c) => c.name == n).firstOrNull,
      },
    );
  }

  @override
  List<Object?> get props => [places, hidden];
}

/// How a thumb on a stick turns into the stick's reading.
class StickFeel extends Equatable {
  const StickFeel({
    this.deadzone = .1,
    this.curve = 1.6,
    this.fullDiagonals = true,
    this.floating = false,
  });

  /// Radius, as a fraction of the throw, that still reads as centred.
  final double deadzone;

  /// Response exponent: 1 is linear, higher gives finer control near the
  /// centre and still reaches full at the rim.
  final double curve;

  /// Map the round throw onto a square, as real pads report, so a diagonal
  /// reaches full on both axes.
  final bool fullDiagonals;

  /// The stick's centre is wherever the thumb lands, instead of fixed.
  final bool floating;

  static final curves = {1.0: 'Linear', 1.6: 'Balanced', 2.2: 'Precise'};

  /// [x], [y] in -1..1 (the thumb's offset, length ≤ 1) to stick units.
  (int, int) apply(double x, double y) {
    final m = math.sqrt(x * x + y * y);
    if (m <= deadzone || m == 0) return (0, 0);
    // Past the dead zone, rescale so the reading starts from 0, then curve.
    final t = math.pow(((math.min(m, 1) - deadzone) / (1 - deadzone)), curve);
    var ux = x / m * t, uy = y / m * t;
    if (fullDiagonals) {
      final edge = math.max((x / m).abs(), (y / m).abs());
      ux /= edge;
      uy /= edge;
    }
    int units(double v) => (v.clamp(-1.0, 1.0) * 32767).round();
    return (units(ux), units(uy));
  }

  StickFeel copyWith({
    double? deadzone,
    double? curve,
    bool? fullDiagonals,
    bool? floating,
  }) => StickFeel(
    deadzone: deadzone ?? this.deadzone,
    curve: curve ?? this.curve,
    fullDiagonals: fullDiagonals ?? this.fullDiagonals,
    floating: floating ?? this.floating,
  );

  Json toJson() => {
    'dz': deadzone,
    'curve': curve,
    'square': fullDiagonals,
    'float': floating,
  };
  factory StickFeel.fromJson(Object? v) {
    const d = StickFeel();
    if (v is! Map) return d;
    double num0(Object? x, double def) => x is num ? x.toDouble() : def;
    return StickFeel(
      deadzone: num0(v['dz'], d.deadzone).clamp(0, .4),
      curve: num0(v['curve'], d.curve).clamp(1, 3),
      fullDiagonals: v['square'] is bool ? v['square'] as bool : true,
      floating: v['float'] == true,
    );
  }

  @override
  List<Object?> get props => [deadzone, curve, fullDiagonals, floating];
}

/// Pad inputs a macro can press, by name.
const padInputs = <String, int>{
  'A': PadBit.a,
  'B': PadBit.b,
  'X': PadBit.x,
  'Y': PadBit.y,
  'LB': PadBit.lb,
  'RB': PadBit.rb,
  'LT': PadBit.lt,
  'RT': PadBit.rt,
  'Up': PadBit.up,
  'Down': PadBit.down,
  'Left': PadBit.left,
  'Right': PadBit.right,
  'Back': PadBit.back,
  'Start': PadBit.start,
  'Guide': PadBit.guide,
  'LS': PadBit.ls,
  'RS': PadBit.rs,
};

String describeInputs(int bits) => [
  for (final e in padInputs.entries)
    if (bits & e.value != 0) e.key,
].join(' + ');

/// One step of a macro: hold [bits] for [ms], or just wait when bits is 0.
class MacroStep extends Equatable {
  const MacroStep(this.bits, this.ms);
  final int bits, ms;

  String get describe =>
      bits == 0 ? 'Wait $ms ms' : '${describeInputs(bits)} · $ms ms';

  Json toJson() => {'b': bits, 'ms': ms};
  static MacroStep? fromJson(Object? v) {
    if (v is! Map || v['b'] is! int || v['ms'] is! int) return null;
    return MacroStep(v['b'] as int, (v['ms'] as int).clamp(10, 10000));
  }

  @override
  List<Object?> get props => [bits, ms];
}

enum MacroMode {
  off('Off'),
  hold('Hold'),
  sequence('Macro');

  const MacroMode(this.label);
  final String label;
}

/// What a volume button does while the gamepad is open: nothing special,
/// act as pad buttons while held, or play a timed sequence once per press.
class PadMacro extends Equatable {
  const PadMacro({
    this.mode = MacroMode.off,
    this.holdBits = 0,
    this.steps = const [],
  });
  final MacroMode mode;
  final int holdBits;
  final List<MacroStep> steps;

  bool get active => switch (mode) {
    MacroMode.off => false,
    MacroMode.hold => holdBits != 0,
    MacroMode.sequence => steps.isNotEmpty,
  };

  PadMacro copyWith({MacroMode? mode, int? holdBits, List<MacroStep>? steps}) =>
      PadMacro(
        mode: mode ?? this.mode,
        holdBits: holdBits ?? this.holdBits,
        steps: steps ?? this.steps,
      );

  Json toJson() => {
    'mode': mode.name,
    'hold': holdBits,
    'steps': [for (final s in steps) s.toJson()],
  };
  factory PadMacro.fromJson(Object? v) {
    if (v is! Map) return const PadMacro();
    return PadMacro(
      mode:
          MacroMode.values.where((m) => m.name == v['mode']).firstOrNull ??
          MacroMode.off,
      holdBits: v['hold'] is int ? v['hold'] as int : 0,
      steps: [
        for (final s in v['steps'] is List ? v['steps'] as List : const [])
          ?MacroStep.fromJson(s),
      ],
    );
  }

  @override
  List<Object?> get props => [mode, holdBits, steps];
}

class PadPrefs extends Equatable {
  const PadPrefs({
    this.layouts = const {standardName: PadLayout.standard},
    this.current = standardName,
    this.feel = const StickFeel(),
    this.rumble = 1,
    this.volumeUp = const PadMacro(),
    this.volumeDown = const PadMacro(),
  });

  static const standardName = 'Standard';

  final Map<String, PadLayout> layouts;
  final String current;
  final StickFeel feel;

  /// Rumble strength, 0 (off) to 1.
  final double rumble;
  final PadMacro volumeUp, volumeDown;

  PadLayout get layout => layouts[current] ?? PadLayout.standard;
  PadMacro macro(int dir) => dir > 0 ? volumeUp : volumeDown;

  PadPrefs copyWith({
    Map<String, PadLayout>? layouts,
    String? current,
    StickFeel? feel,
    double? rumble,
    PadMacro? volumeUp,
    PadMacro? volumeDown,
  }) => PadPrefs(
    layouts: layouts ?? this.layouts,
    current: current ?? this.current,
    feel: feel ?? this.feel,
    rumble: rumble ?? this.rumble,
    volumeUp: volumeUp ?? this.volumeUp,
    volumeDown: volumeDown ?? this.volumeDown,
  );

  Json toJson() => {
    'layouts': {for (final e in layouts.entries) e.key: e.value.toJson()},
    'current': current,
    'feel': feel.toJson(),
    'rumble': rumble,
    'up': volumeUp.toJson(),
    'down': volumeDown.toJson(),
  };
  factory PadPrefs.fromJson(Object? v) {
    if (v is! Map) return const PadPrefs();
    final layouts = <String, PadLayout>{
      standardName: PadLayout.standard,
      if (v['layouts'] is Map)
        for (final e in (v['layouts'] as Map).entries)
          '${e.key}': PadLayout.fromJson(e.value),
    };
    final current = '${v['current'] ?? standardName}';
    return PadPrefs(
      layouts: layouts,
      current: layouts.containsKey(current) ? current : standardName,
      feel: StickFeel.fromJson(v['feel']),
      rumble: v['rumble'] is num
          ? (v['rumble'] as num).toDouble().clamp(0, 1)
          : 1,
      volumeUp: PadMacro.fromJson(v['up']),
      volumeDown: PadMacro.fromJson(v['down']),
    );
  }

  @override
  List<Object?> get props => [
    layouts,
    current,
    feel,
    rumble,
    volumeUp,
    volumeDown,
  ];
}

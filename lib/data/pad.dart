import 'dart:async';
import 'dart:convert';

import 'pad_prefs.dart';

/// Button bits of a /ws/pad frame (see protocol::PadState), plus the two
/// triggers, which only exist on this side: a held trigger is sent as 255.
abstract final class PadBit {
  static const a = 1 << 0, b = 1 << 1, x = 1 << 2, y = 1 << 3;
  static const lb = 1 << 4, rb = 1 << 5;
  static const back = 1 << 6, start = 1 << 7, guide = 1 << 8;
  static const ls = 1 << 9, rs = 1 << 10;
  static const up = 1 << 11, down = 1 << 12, left = 1 << 13, right = 1 << 14;
  static const lt = 1 << 15, rt = 1 << 16;

  /// The bits that go on the wire as buttons.
  static const wire = (1 << 15) - 1;
}

/// A rumble request from the rig: motor strengths 0..65535, and how long in
/// ms (0 = until the next one). Both strengths 0 means stop.
class Rumble {
  const Rumble(this.strong, this.weak, this.ms);
  final int strong, weak, ms;
  bool get stop => strong == 0 && weak == 0;

  static Rumble? parse(String text) {
    try {
      final r = (jsonDecode(text) as Map)['rumble'];
      if (r is! Map) return null;
      int n(Object? v) => v is num ? v.toInt() : 0;
      return Rumble(n(r['strong']), n(r['weak']), n(r['ms']));
    } catch (_) {
      return null;
    }
  }
}

/// The phone's side of the virtual Xbox 360 pad. Every frame carries the
/// whole state, so a dropped one is fixed by the next; frames are coalesced
/// to [_gap] and the state is resent every second so the rig can tell a
/// quiet pad from a lost one.
class PadController {
  PadController(this._send);
  final bool Function(String) _send;

  static const _gap = Duration(milliseconds: 8);
  static const _keepAlive = Duration(seconds: 1);

  StickFeel feel = const StickFeel();

  /// Inputs held per source (a control, a macro), so two of them holding the
  /// same button don't fight: it is released when the last one lets go.
  final _held = <Object, int>{};
  int _lx = 0, _ly = 0, _rx = 0, _ry = 0;

  String? _lastSent;
  DateTime _sentAt = DateTime(0);
  Timer? _flush, _keep;

  int get held => _held.values.fold(0, (a, b) => a | b);

  Map<String, int> get frame {
    final h = held;
    return {
      'b': h & PadBit.wire,
      'lx': _lx,
      'ly': _ly,
      'rx': _rx,
      'ry': _ry,
      'lt': h & PadBit.lt != 0 ? 255 : 0,
      'rt': h & PadBit.rt != 0 ? 255 : 0,
    };
  }

  void start() {
    _keep ??= Timer.periodic(_keepAlive, (_) => resend());
  }

  /// [bits] are everything [source] holds right now.
  void hold(Object source, int bits) {
    final was = held;
    bits == 0 ? _held.remove(source) : _held[source] = bits;
    if (held != was) _dirty(urgent: true);
  }

  /// The thumb's offset on a stick, [x], [y] in -1..1 (y down), shaped by
  /// [feel].
  void stick({required bool left, required double x, required double y}) {
    final (sx, sy) = feel.apply(x, y);
    if (left) {
      if (sx == _lx && sy == _ly) return;
      _lx = sx;
      _ly = sy;
    } else {
      if (sx == _rx && sy == _ry) return;
      _rx = sx;
      _ry = sy;
    }
    _dirty();
  }

  /// Plays [steps] once under [source]. Returns when done or [cancelled].
  Future<void> play(
    Object source,
    List<MacroStep> steps, {
    bool Function()? cancelled,
  }) async {
    try {
      for (final s in steps) {
        if (cancelled?.call() ?? false) return;
        hold(source, s.bits);
        await Future<void>.delayed(Duration(milliseconds: s.ms));
      }
    } finally {
      hold(source, 0);
    }
  }

  /// Sends the current state even if it hasn't changed.
  void resend() {
    _lastSent = null;
    _dirty(urgent: true);
  }

  /// Lets go of everything.
  void reset() {
    _held.clear();
    _lx = _ly = _rx = _ry = 0;
    resend();
  }

  void _dirty({bool urgent = false}) {
    if (_flush != null && !urgent) return;
    final wait = _gap - DateTime.now().difference(_sentAt);
    if (urgent || wait <= Duration.zero) return _send0();
    _flush = Timer(wait, _send0);
  }

  void _send0() {
    _flush?.cancel();
    _flush = null;
    final json = jsonEncode(frame);
    if (json == _lastSent) return;
    if (_send(json)) _lastSent = json;
    _sentAt = DateTime.now();
  }

  void dispose() {
    _flush?.cancel();
    _keep?.cancel();
  }
}

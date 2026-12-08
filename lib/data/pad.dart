import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

/// Button bits of a /ws/pad frame (see protocol::PadState).
abstract final class PadBit {
  static const a = 1 << 0, b = 1 << 1, x = 1 << 2, y = 1 << 3;
  static const lb = 1 << 4, rb = 1 << 5;
  static const back = 1 << 6, start = 1 << 7, guide = 1 << 8;
  static const ls = 1 << 9, rs = 1 << 10;
  static const up = 1 << 11, down = 1 << 12, left = 1 << 13, right = 1 << 14;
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

  /// Buttons held per control, so two fingers on one button don't fight.
  final _held = <Object, int>{};
  int _lx = 0, _ly = 0, _rx = 0, _ry = 0, _lt = 0, _rt = 0;

  String? _lastSent;
  DateTime _sentAt = DateTime(0);
  Timer? _flush, _keep;

  int get buttons => _held.values.fold(0, (a, b) => a | b);

  Map<String, int> get frame => {
    'b': buttons,
    'lx': _lx,
    'ly': _ly,
    'rx': _rx,
    'ry': _ry,
    'lt': _lt,
    'rt': _rt,
  };

  void start() {
    _keep ??= Timer.periodic(_keepAlive, (_) => resend());
  }

  /// [bits] are everything [source] holds right now.
  void hold(Object source, int bits) {
    final was = buttons;
    bits == 0 ? _held.remove(source) : _held[source] = bits;
    if (buttons != was) _dirty(urgent: true);
  }

  /// [x], [y] in -1..1, y down. A small radial dead zone hides a resting
  /// thumb's wobble; past it the range is rescaled so it still reaches 1.
  void stick({required bool left, required double x, required double y}) {
    const dead = .08;
    final m = math.sqrt(x * x + y * y);
    var sx = 0, sy = 0;
    if (m > dead) {
      final k = (math.min(m, 1) - dead) / (1 - dead) / m;
      sx = (x * k * 32767).round();
      sy = (y * k * 32767).round();
    }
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

  void trigger({required bool left, required bool down}) {
    final v = down ? 255 : 0;
    if (left) {
      if (_lt == v) return;
      _lt = v;
    } else {
      if (_rt == v) return;
      _rt = v;
    }
    _dirty(urgent: true);
  }

  /// Sends the current state even if it hasn't changed.
  void resend() {
    _lastSent = null;
    _dirty(urgent: true);
  }

  /// Lets go of everything.
  void reset() {
    _held.clear();
    _lx = _ly = _rx = _ry = _lt = _rt = 0;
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

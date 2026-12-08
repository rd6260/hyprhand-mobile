import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../blocs/deck_bloc.dart';
import '../../blocs/nav_cubit.dart';
import '../../blocs/pad_cubit.dart';
import '../../data/deck_socket.dart';
import '../../data/native.dart';
import '../../data/pad.dart';
import '../../data/pad_prefs.dart';
import '../palette.dart';
import '../widgets.dart';

/// The phone as an Xbox 360 pad. The rig makes the controller when this
/// screen opens and removes it when it closes.
class GamepadScreen extends StatefulWidget {
  const GamepadScreen({super.key});
  @override
  State<GamepadScreen> createState() => _GamepadScreenState();
}

class _GamepadScreenState extends State<GamepadScreen> {
  late final _repo = context.read<DeckBloc>().repo;
  late final _native = context.read<Native>();
  late final _prefs = context.read<PadCubit>();
  late final PadController _pad = PadController(_repo.sendPad);
  final _subs = <StreamSubscription<Object?>>[];
  Link _link = Link.connecting;

  /// The layout being edited, or null while playing.
  PadLayout? _draft;
  PadControl? _selected;

  // Volume-button macros: one source each, and whether a sequence runs.
  static const _volSource = {1: #volumeUp, -1: #volumeDown};
  final _running = <int>{};

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    _pad.feel = _prefs.state.feel;
    _subs.addAll([
      _repo.padLinks.listen((l) {
        if (l == Link.online) _pad.resend();
        // No rig, no game: don't leave the motor running.
        if (l != Link.online) _native.rumble(0, 0);
        if (mounted) setState(() => _link = l);
      }),
      _repo.padMessages.listen(_onRumble),
      _native.volumeKeys.listen((k) => _volumeDown(k.$1, held: k.$2)),
      _native.volumeKeyUps.listen(_volumeUp),
    ]);
    _repo.padOpen();
    _pad.start();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _native.rumble(0, 0);
    _pad.reset();
    _pad.dispose();
    _repo.padClose();
    SystemChrome.setPreferredOrientations(const []);
    super.dispose();
  }

  void _onRumble(String text) {
    final r = Rumble.parse(text);
    if (r == null) return;
    final k = _prefs.state.rumble;
    if (r.stop || k == 0) return unawaited(_native.rumble(0, 0));
    // A phone has one motor: the heavy one leads, the light one adds a bit.
    final m = math.max(r.strong, r.weak * .6) / 65535;
    final amp = (m * k * 255).round().clamp(1, 255);
    unawaited(_native.rumble(amp, r.ms == 0 ? 10000 : r.ms.clamp(10, 10000)));
  }

  void _volumeDown(int dir, {required bool held}) {
    final m = _prefs.state.macro(dir);
    if (!m.active || _draft != null || held) return;
    final src = _volSource[dir]!;
    switch (m.mode) {
      case MacroMode.hold:
        _pad.hold(src, m.holdBits);
      case MacroMode.sequence:
        // One run at a time: presses during a run are dropped.
        if (!_running.add(dir)) return;
        _pad
            .play(src, m.steps, cancelled: () => !mounted)
            .whenComplete(() => _running.remove(dir));
      case MacroMode.off:
        break;
    }
  }

  void _volumeUp(int dir) {
    if (_prefs.state.macro(dir).mode == MacroMode.hold) {
      _pad.hold(_volSource[dir]!, 0);
    }
  }

  void _edit() {
    _pad.reset();
    setState(() {
      _draft = _prefs.state.layout;
      _selected = null;
    });
  }

  void _endEdit({required bool save}) {
    if (save && _draft != null) _prefs.saveLayout(_draft!);
    setState(() {
      _draft = null;
      _selected = null;
    });
  }

  Future<void> _settings() =>
      deckSheet<void>(context, _PadSettings(onEdit: _edit));

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PadCubit>().state;
    _pad.feel = prefs.feel;
    final layout = _draft ?? prefs.layout;
    return RepositoryProvider<PadController>.value(
      value: _pad,
      child: ColoredBox(
        color: context.pal.bg,
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, c) {
              // Until the rotation lands (or if the OS won't rotate), turn the
              // pad itself so it is always laid out landscape.
              final turn = c.maxHeight > c.maxWidth;
              return RotatedBox(
                quarterTurns: turn ? 1 : 0,
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: _Pad(
                          layout: layout,
                          floating: prefs.feel.floating,
                          editing: _draft != null,
                          selected: _selected,
                          onSelect: (c) => setState(() => _selected = c),
                          onMove: (c, p) =>
                              setState(() => _draft = _draft!.place(c, p)),
                        ),
                      ),
                      if (_draft == null)
                        Align(
                          alignment: Alignment.topCenter,
                          child: _TopBar(link: _link, onSettings: _settings),
                        )
                      else
                        Align(
                          // Out of the way of what is being edited.
                          alignment:
                              _selected != null && layout.of(_selected!).cy < .5
                              ? Alignment.bottomCenter
                              : Alignment.topCenter,
                          child: _EditBar(
                            layout: layout,
                            selected: _selected,
                            onChange: (l) => setState(() => _draft = l),
                            onDone: (save) => _endEdit(save: save),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.link, required this.onSettings});
  final Link link;
  final VoidCallback onSettings;
  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Close gamepad',
              onPressed: () => context.read<NavCubit>().back(),
              icon: Icon(Icons.close, color: p.onVar),
            ),
            IconButton(
              tooltip: 'Gamepad settings',
              onPressed: onSettings,
              icon: Icon(Icons.tune, color: p.onVar),
            ),
          ],
        ),
        Text(
          switch (link) {
            Link.online => 'CONTROLLER ON',
            Link.connecting => 'CONNECTING…',
            Link.offline => 'OFFLINE',
          },
          style: TextStyle(
            fontFamily: display,
            fontSize: 11,
            letterSpacing: 1.2,
            color: link == Link.online ? p.primary : p.secondary,
          ),
        ),
      ],
    );
  }
}

/// Lays the controls out from [layout]; in edit mode they don't play, they
/// move.
class _Pad extends StatelessWidget {
  const _Pad({
    required this.layout,
    required this.floating,
    required this.editing,
    required this.selected,
    required this.onSelect,
    required this.onMove,
  });
  final PadLayout layout;
  final bool floating, editing;
  final PadControl? selected;
  final ValueChanged<PadControl?> onSelect;
  final void Function(PadControl, Placement) onMove;

  Widget _control(PadControl c, double w, double h) => switch (c) {
    PadControl.lt => _Trigger(bit: PadBit.lt, label: 'LT', w: w, h: h),
    PadControl.rt => _Trigger(bit: PadBit.rt, label: 'RT', w: w, h: h),
    PadControl.lb => _Button(bit: PadBit.lb, label: 'LB', w: w, h: h),
    PadControl.rb => _Button(bit: PadBit.rb, label: 'RB', w: w, h: h),
    PadControl.leftStick => _Stick(left: true, size: w, floating: floating),
    PadControl.rightStick => _Stick(left: false, size: w, floating: floating),
    PadControl.dpad => _DPad(size: w),
    PadControl.face => _Face(size: w),
    PadControl.back => _Button(
      bit: PadBit.back,
      icon: Icons.view_agenda_outlined,
      tip: 'Back',
      w: w,
      h: h,
    ),
    PadControl.guide => _Button(
      bit: PadBit.guide,
      icon: Icons.radio_button_checked,
      tip: 'Guide',
      w: w,
      h: h,
    ),
    PadControl.start => _Button(
      bit: PadBit.start,
      icon: Icons.menu,
      tip: 'Start',
      w: w,
      h: h,
    ),
    PadControl.ls => _Button(bit: PadBit.ls, label: 'LS', w: w, h: h),
    PadControl.rs => _Button(bit: PadBit.rs, label: 'RS', w: w, h: h),
  };

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final (bw, bh) = (box.maxWidth, box.maxHeight);
      final p = context.pal;
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: editing ? () => onSelect(null) : null,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            for (final c in PadControl.values)
              if (editing || !layout.hidden.contains(c))
                () {
                  final pl = layout.of(c);
                  final w = pl.w * bh, h = pl.h * bh;
                  // Keep every control whole on screen, whatever the aspect.
                  final x = (pl.cx * bw).clamp(
                    w / 2,
                    math.max(w / 2, bw - w / 2),
                  );
                  final y = (pl.cy * bh).clamp(
                    h / 2,
                    math.max(h / 2, bh - h / 2),
                  );
                  final hidden = layout.hidden.contains(c);
                  Widget child = KeyedSubtree(
                    key: ValueKey(c),
                    child: _control(c, w, h),
                  );
                  if (editing) {
                    child = _EditTarget(
                      selected: selected == c,
                      hidden: hidden,
                      label: c.label,
                      onSelect: () => onSelect(c),
                      onDrag: (d) => onMove(
                        c,
                        pl.moved(
                          ((x + d.dx) / bw).clamp(0.0, 1.0),
                          ((y + d.dy) / bh).clamp(0.0, 1.0),
                        ),
                      ),
                      color: p.primary,
                      child: child,
                    );
                  }
                  return Positioned(
                    left: x - w / 2,
                    top: y - h / 2,
                    width: w,
                    height: h,
                    child: child,
                  );
                }(),
          ],
        ),
      );
    },
  );
}

/// A control in edit mode: tap to select, drag to move; it doesn't play.
class _EditTarget extends StatelessWidget {
  const _EditTarget({
    required this.selected,
    required this.hidden,
    required this.label,
    required this.onSelect,
    required this.onDrag,
    required this.color,
    required this.child,
  });
  final bool selected, hidden;
  final String label;
  final VoidCallback onSelect;
  final ValueChanged<Offset> onDrag;
  final Color color;
  final Widget child;
  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: 'Edit $label',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onSelect,
      onPanStart: (_) => onSelect(),
      onPanUpdate: (d) => onDrag(d.delta),
      child: Opacity(
        opacity: hidden ? .3 : 1,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border.all(
              color: selected ? color : color.withValues(alpha: .25),
              width: selected ? 2 : 1,
            ),
            borderRadius: BorderRadius.circular(6),
          ),
          child: IgnorePointer(child: ExcludeSemantics(child: child)),
        ),
      ),
    ),
  );
}

class _EditBar extends StatelessWidget {
  const _EditBar({
    required this.layout,
    required this.selected,
    required this.onChange,
    required this.onDone,
  });
  final PadLayout layout;
  final PadControl? selected;
  final ValueChanged<PadLayout> onChange;
  final ValueChanged<bool> onDone;
  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final c = selected;
    final std = c == null ? null : PadLayout.standard.of(c);
    final scale = c == null ? 1.0 : layout.of(c).w / std!.w;
    Widget btn(String l, VoidCallback f, {bool main = false}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: IntrinsicWidth(
        child: DeckButton(
          l,
          height: 38,
          tone: main ? Tone.primary : Tone.normal,
          onTap: f,
        ),
      ),
    );
    return Container(
      constraints: const BoxConstraints(maxWidth: 520),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: p.surface.withValues(alpha: .96),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.outline),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              btn('Cancel', () => onDone(false)),
              btn('Reset', () => onChange(PadLayout.standard)),
              btn('Done', () => onDone(true), main: true),
            ],
          ),
          if (c != null) ...[
            const SizedBox(height: 6),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 84,
                  child: Text(
                    c.label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontFamily: display, color: p.primary),
                  ),
                ),
                SizedBox(
                  width: 200,
                  child: Slider(
                    value: scale.clamp(.5, 2.0),
                    min: .5,
                    max: 2,
                    onChanged: (k) {
                      final pl = layout.of(c);
                      onChange(
                        layout.place(
                          c,
                          Placement(pl.cx, pl.cy, std!.w * k, std.h * k),
                        ),
                      );
                    },
                  ),
                ),
                btn(
                  layout.hidden.contains(c) ? 'Show' : 'Hide',
                  () => onChange(layout.hide(c, !layout.hidden.contains(c))),
                ),
              ],
            ),
          ] else
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Drag a control to move it, tap it to resize or hide it.',
                style: TextStyle(fontSize: 12, color: p.onVar),
              ),
            ),
        ],
      ),
    );
  }
}

/// Raw pointers, not gestures: every control must work while other fingers
/// are down elsewhere, which the gesture arena would not allow.
mixin _Pointers<T extends StatefulWidget> on State<T> {
  final pts = <int, Offset>{};
  late final PadController pad;

  @override
  void initState() {
    super.initState();
    pad = context.read<PadController>();
  }

  @override
  void dispose() {
    pad.hold(this, 0);
    super.dispose();
  }

  void changed();

  Widget pointers(Widget child) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: (e) {
      pts[e.pointer] = e.localPosition;
      changed();
    },
    onPointerMove: (e) {
      if (!pts.containsKey(e.pointer)) return;
      pts[e.pointer] = e.localPosition;
      changed();
    },
    onPointerUp: (e) {
      pts.remove(e.pointer);
      changed();
    },
    onPointerCancel: (e) {
      pts.remove(e.pointer);
      changed();
    },
    child: child,
  );
}

/// Calls [tick] only when something newly goes down.
void _feel(BuildContext context, int was, int now) {
  if (now & ~was != 0) tick(context);
}

class _Button extends StatefulWidget {
  const _Button({
    required this.bit,
    required this.w,
    required this.h,
    this.label,
    this.icon,
    this.tip,
  });
  final int bit;
  final double w, h;
  final String? label, tip;
  final IconData? icon;
  @override
  State<_Button> createState() => _ButtonState();
}

class _ButtonState extends State<_Button> with _Pointers {
  bool _down = false;

  @override
  void changed() {
    final down = pts.isNotEmpty;
    if (down == _down) return;
    if (down) tick(context);
    setState(() => _down = down);
    pad.hold(this, down ? widget.bit : 0);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final fg = _down ? p.onPrimary : p.on;
    final round = (widget.w - widget.h).abs() < 1;
    final body = AnimatedContainer(
      duration: const Duration(milliseconds: 60),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _down ? p.primary : p.low,
        shape: round ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: round ? null : BorderRadius.circular(10),
        border: Border.all(color: _down ? p.primary : p.outline),
      ),
      child: FittedBox(
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: widget.icon != null
              ? Icon(widget.icon, size: widget.h * .42, color: fg)
              : Text(
                  widget.label ?? '',
                  style: TextStyle(
                    fontFamily: display,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
        ),
      ),
    );
    return Semantics(
      button: true,
      label: widget.tip ?? widget.label,
      child: pointers(
        widget.tip == null ? body : Tooltip(message: widget.tip, child: body),
      ),
    );
  }
}

/// A digital trigger: fully pulled while held.
class _Trigger extends StatefulWidget {
  const _Trigger({
    required this.bit,
    required this.label,
    required this.w,
    required this.h,
  });
  final int bit;
  final String label;
  final double w, h;
  @override
  State<_Trigger> createState() => _TriggerState();
}

class _TriggerState extends State<_Trigger> with _Pointers {
  bool _down = false;

  @override
  void changed() {
    final down = pts.isNotEmpty;
    if (down == _down) return;
    if (down) tick(context);
    setState(() => _down = down);
    pad.hold(this, down ? widget.bit : 0);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Semantics(
      button: true,
      label: widget.bit == PadBit.lt ? 'Left trigger' : 'Right trigger',
      child: pointers(
        AnimatedContainer(
          duration: const Duration(milliseconds: 60),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _down ? p.primary : p.low,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(18),
              bottom: Radius.circular(8),
            ),
            border: Border.all(color: _down ? p.primary : p.outline),
          ),
          child: FittedBox(
            child: Text(
              widget.label,
              style: TextStyle(
                fontFamily: display,
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: _down ? p.onPrimary : p.on,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An analog stick driven by the first finger down. Fixed: offsets count
/// from the centre of the base. Floating: from wherever the thumb landed,
/// so it never has to find the centre first.
class _Stick extends StatefulWidget {
  const _Stick({
    required this.left,
    required this.size,
    required this.floating,
  });
  final bool left, floating;
  final double size;
  @override
  State<_Stick> createState() => _StickState();
}

class _StickState extends State<_Stick> with _Pointers {
  Offset _v = Offset.zero;
  Offset? _origin;
  int? _finger;

  @override
  void dispose() {
    pad.stick(left: widget.left, x: 0, y: 0);
    super.dispose();
  }

  @override
  void changed() {
    final r = widget.size / 2;
    if (_finger != null && !pts.containsKey(_finger)) _finger = null;
    if (_finger == null && pts.isNotEmpty) {
      _finger = pts.keys.first;
      _origin = widget.floating ? pts[_finger] : Offset(r, r);
    }
    final at = _finger == null ? null : pts[_finger];
    // Full throw is a little short of the rim, so a thumb reaches it.
    var v = at == null ? Offset.zero : (at - _origin!) / (r * .78);
    if (v.distance > 1) v /= v.distance;
    if (at == null) _origin = null;
    if (v == _v && at != null) return;
    setState(() => _v = v);
    pad.stick(left: widget.left, x: v.dx, y: v.dy);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final s = widget.size;
    final knob = s * .44;
    final on = _finger != null;
    final c = _origin ?? Offset(s / 2, s / 2);
    final k = c + _v * (s - knob) / 2;
    return Semantics(
      label: widget.left ? 'Left stick' : 'Right stick',
      child: pointers(
        SizedBox.square(
          dimension: s,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: p.low,
                    border: Border.all(color: on ? p.primary : p.outline),
                  ),
                ),
              ),
              Positioned(
                left: k.dx - knob / 2,
                top: k.dy - knob / 2,
                child: Container(
                  width: knob,
                  height: knob,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: on ? p.primary.withValues(alpha: .35) : p.high,
                    border: Border.all(color: on ? p.primary : p.outline),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// D-pad: the direction from the centre picks one of eight, so a thumb can
/// roll into diagonals without lifting.
class _DPad extends StatefulWidget {
  const _DPad({required this.size});
  final double size;
  @override
  State<_DPad> createState() => _DPadState();
}

class _DPadState extends State<_DPad> with _Pointers {
  int _bits = 0;

  int _dir(Offset at) {
    final r = widget.size / 2;
    final d = at - Offset(r, r);
    if (d.distance < r * .18) return 0;
    // Eight 45° sectors, starting at right and going clockwise (y is down).
    final s = ((math.atan2(d.dy, d.dx) / (math.pi / 4)).round() + 8) % 8;
    const bits = [
      PadBit.right,
      PadBit.right | PadBit.down,
      PadBit.down,
      PadBit.down | PadBit.left,
      PadBit.left,
      PadBit.left | PadBit.up,
      PadBit.up,
      PadBit.up | PadBit.right,
    ];
    return bits[s];
  }

  @override
  void changed() {
    final bits = pts.values.fold(0, (a, p) => a | _dir(p));
    if (bits == _bits) return;
    _feel(context, _bits, bits);
    setState(() => _bits = bits);
    pad.hold(this, bits);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final s = widget.size;
    final arm = s / 3;
    Widget dir(int bit, IconData icon, Alignment a) {
      final on = _bits & bit != 0;
      return Align(
        alignment: a,
        child: Container(
          width: arm,
          height: arm,
          decoration: BoxDecoration(
            color: on ? p.primary : p.low,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: on ? p.primary : p.outline),
          ),
          child: FittedBox(
            child: Icon(icon, color: on ? p.onPrimary : p.onVar),
          ),
        ),
      );
    }

    return Semantics(
      label: 'D-pad',
      child: pointers(
        SizedBox.square(
          dimension: s,
          child: Stack(
            children: [
              Center(
                child: Container(width: arm, height: arm, color: p.low),
              ),
              dir(PadBit.up, Icons.arrow_drop_up, Alignment.topCenter),
              dir(PadBit.down, Icons.arrow_drop_down, Alignment.bottomCenter),
              dir(PadBit.left, Icons.arrow_left, Alignment.centerLeft),
              dir(PadBit.right, Icons.arrow_right, Alignment.centerRight),
            ],
          ),
        ),
      ),
    );
  }
}

/// A, B, X, Y in a diamond. Each finger presses the button nearest to it, so
/// sliding a thumb between them works, and two fingers can hold two.
class _Face extends StatefulWidget {
  const _Face({required this.size});
  final double size;
  @override
  State<_Face> createState() => _FaceState();
}

class _FaceState extends State<_Face> with _Pointers {
  int _bits = 0;

  static const _buttons = [
    (PadBit.y, 'Y', Alignment.topCenter),
    (PadBit.x, 'X', Alignment.centerLeft),
    (PadBit.b, 'B', Alignment.centerRight),
    (PadBit.a, 'A', Alignment.bottomCenter),
  ];

  int _near(Offset at) {
    final s = widget.size, r = s / 2, btn = s * .36;
    var best = 0;
    var bestD = double.infinity;
    for (final (bit, _, a) in _buttons) {
      final c = Offset(r + a.x * (r - btn / 2), r + a.y * (r - btn / 2));
      final d = (at - c).distance;
      if (d < bestD) (best, bestD) = (bit, d);
    }
    return bestD <= btn * .95 ? best : 0;
  }

  @override
  void changed() {
    final bits = pts.values.fold(0, (a, p) => a | _near(p));
    if (bits == _bits) return;
    _feel(context, _bits, bits);
    setState(() => _bits = bits);
    pad.hold(this, bits);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final s = widget.size, btn = s * .36;
    return Semantics(
      label: 'A B X Y buttons',
      child: pointers(
        SizedBox.square(
          dimension: s,
          child: Stack(
            children: [
              for (final (bit, label, a) in _buttons)
                Align(
                  alignment: a,
                  child: Container(
                    width: btn,
                    height: btn,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _bits & bit != 0 ? p.primary : p.low,
                      border: Border.all(
                        color: _bits & bit != 0 ? p.primary : p.outline,
                      ),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontFamily: display,
                        fontSize: btn * .38,
                        fontWeight: FontWeight.w600,
                        color: _bits & bit != 0 ? p.onPrimary : p.on,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Settings sheet ────────────────────────────────────────────────────────────

Future<String?> _askName(BuildContext context, String title, String init) {
  final c = TextEditingController(text: init);
  final p = context.pal;
  return showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      backgroundColor: p.surface,
      title: Text(title, style: TextStyle(fontSize: 16, color: p.on)),
      content: TextField(
        controller: c,
        autofocus: true,
        onSubmitted: (v) => Navigator.pop(d, v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(d),
          child: Text('Cancel', style: TextStyle(color: p.onVar)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(d, c.text.trim()),
          child: const Text('Save'),
        ),
      ],
    ),
  );
}

class _PadSettings extends StatelessWidget {
  const _PadSettings({required this.onEdit});
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final s = context.watch<PadCubit>().state;
    final cubit = context.read<PadCubit>();
    final std = s.current == PadPrefs.standardName;
    Widget row(List<Widget> c) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(spacing: 6, runSpacing: 6, children: c),
    );
    Widget act(String l, VoidCallback? f, {Tone tone = Tone.normal}) =>
        IntrinsicWidth(
          child: DeckButton(l, height: 40, tone: tone, onTap: f),
        );
    Widget sub(String t) => Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Text(t, style: TextStyle(fontSize: 13, color: p.onVar)),
    );

    Future<void> saveAs() async {
      final name = await _askName(context, 'Save layout as', '');
      if (name == null || name.isEmpty) return;
      cubit.saveAs(name);
    }

    Future<void> rename() async {
      final name = await _askName(context, 'Rename layout', s.current);
      if (name == null || name.isEmpty || name == s.current) return;
      cubit.rename(s.current, name);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Layout'),
        Seg<String>(
          items: {for (final n in s.layouts.keys) n: n},
          value: s.current,
          onChanged: cubit.select,
        ),
        row([
          act('Edit', () {
            Navigator.pop(context);
            onEdit();
          }, tone: Tone.primary),
          act('Save as…', saveAs),
          if (!std) act('Rename…', rename),
          if (!std)
            act('Delete', () async {
              if (await confirm(context, 'Delete “${s.current}”?', 'Delete')) {
                cubit.delete(s.current);
              }
            }, tone: Tone.danger),
        ]),
        const SizedBox(height: 18),
        const SectionLabel('Sticks'),
        sub('Response'),
        Seg<double>(
          items: StickFeel.curves,
          value: s.feel.curve,
          onChanged: (v) => cubit.setFeel(s.feel.copyWith(curve: v)),
        ),
        sub('Dead zone · ${(s.feel.deadzone * 100).round()}%'),
        Slider(
          value: s.feel.deadzone,
          max: .3,
          divisions: 30,
          onChanged: (v) => cubit.setFeel(s.feel.copyWith(deadzone: v)),
        ),
        sub('Centre'),
        Seg<bool>(
          items: const {false: 'Fixed', true: 'Where you touch'},
          value: s.feel.floating,
          onChanged: (v) => cubit.setFeel(s.feel.copyWith(floating: v)),
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                'Full-strength diagonals',
                style: TextStyle(fontSize: 13, color: p.onVar),
              ),
            ),
            Switch(
              value: s.feel.fullDiagonals,
              onChanged: (v) =>
                  cubit.setFeel(s.feel.copyWith(fullDiagonals: v)),
            ),
          ],
        ),
        const SizedBox(height: 10),
        const SectionLabel('Rumble'),
        sub(s.rumble == 0 ? 'Off' : '${(s.rumble * 100).round()}%'),
        Slider(value: s.rumble, divisions: 10, onChanged: cubit.setRumble),
        const SizedBox(height: 10),
        const SectionLabel('Volume buttons'),
        Text(
          'While the gamepad is open. Hold: the button acts as pad buttons '
          'while you hold it. Macro: each press plays the steps once.',
          style: TextStyle(fontSize: 12, height: 1.4, color: p.onVar),
        ),
        for (final dir in const [1, -1]) _MacroEditor(dir: dir),
      ],
    );
  }
}

/// Inputs to pick from, as toggles.
class _InputPicker extends StatelessWidget {
  const _InputPicker({required this.bits, required this.onChanged});
  final int bits;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 4,
    runSpacing: 4,
    children: [
      for (final e in padInputs.entries)
        IntrinsicWidth(
          child: DeckButton(
            e.key,
            height: 34,
            selected: bits & e.value != 0,
            onTap: () => onChanged(bits ^ e.value),
          ),
        ),
    ],
  );
}

class _MacroEditor extends StatefulWidget {
  const _MacroEditor({required this.dir});
  final int dir;
  @override
  State<_MacroEditor> createState() => _MacroEditorState();
}

class _MacroEditorState extends State<_MacroEditor> {
  int _pick = 0;
  int _ms = 100;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final cubit = context.read<PadCubit>();
    final m = context.watch<PadCubit>().state.macro(widget.dir);
    void set(PadMacro v) => cubit.setMacro(widget.dir, v);
    return Panel(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.dir > 0 ? 'Volume up' : 'Volume down',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Seg<MacroMode>(
            items: {for (final v in MacroMode.values) v: v.label},
            value: m.mode,
            onChanged: (v) => set(m.copyWith(mode: v)),
          ),
          if (m.mode == MacroMode.hold) ...[
            const SizedBox(height: 8),
            _InputPicker(
              bits: m.holdBits,
              onChanged: (b) => set(m.copyWith(holdBits: b)),
            ),
          ],
          if (m.mode == MacroMode.sequence) ...[
            for (final (i, st) in m.steps.indexed)
              Row(
                children: [
                  Text('${i + 1}.', style: TextStyle(color: p.onVar)),
                  const SizedBox(width: 8),
                  Expanded(child: Text(st.describe)),
                  IconButton(
                    tooltip: 'Remove step ${i + 1}',
                    icon: Icon(Icons.close, size: 18, color: p.onVar),
                    onPressed: () =>
                        set(m.copyWith(steps: [...m.steps]..removeAt(i))),
                  ),
                ],
              ),
            if (m.steps.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  'No steps yet: pick buttons and a time, then add them.',
                  style: TextStyle(fontSize: 12, color: p.onVar),
                ),
              ),
            const SizedBox(height: 6),
            _InputPicker(
              bits: _pick,
              onChanged: (b) => setState(() => _pick = b),
            ),
            const SizedBox(height: 6),
            Seg<int>(
              items: const {
                50: '50 ms',
                100: '100 ms',
                250: '250 ms',
                500: '500 ms',
              },
              value: _ms,
              onChanged: (v) => setState(() => _ms = v),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              children: [
                IntrinsicWidth(
                  child: DeckButton(
                    'Add press',
                    height: 40,
                    tone: Tone.primary,
                    onTap: _pick == 0
                        ? null
                        : () {
                            set(
                              m.copyWith(
                                steps: [...m.steps, MacroStep(_pick, _ms)],
                              ),
                            );
                            setState(() => _pick = 0);
                          },
                  ),
                ),
                IntrinsicWidth(
                  child: DeckButton(
                    'Add wait',
                    height: 40,
                    onTap: () =>
                        set(m.copyWith(steps: [...m.steps, MacroStep(0, _ms)])),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

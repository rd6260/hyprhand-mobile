import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../blocs/deck_bloc.dart';
import '../../blocs/nav_cubit.dart';
import '../../data/deck_socket.dart';
import '../../data/pad.dart';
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
  late final PadController _pad = PadController(_repo.sendPad);
  late final StreamSubscription<Link> _links;
  Link _link = Link.connecting;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    _links = _repo.padLinks.listen((l) {
      if (l == Link.online) _pad.resend();
      if (mounted) setState(() => _link = l);
    });
    _repo.padOpen();
    _pad.start();
  }

  @override
  void dispose() {
    _pad.reset();
    _pad.dispose();
    _links.cancel();
    _repo.padClose();
    SystemChrome.setPreferredOrientations(const []);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
                child: _Layout(link: _link),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Layout extends StatelessWidget {
  const _Layout({required this.link});
  final Link link;
  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Expanded(flex: 5, child: _Side(left: true)),
          Expanded(
            flex: 3,
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      tooltip: 'Close gamepad',
                      onPressed: () => context.read<NavCubit>().back(),
                      icon: Icon(Icons.close, color: p.onVar),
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
                const Spacer(),
                const FittedBox(
                  child: Row(
                    children: [
                      _Button(
                        bit: PadBit.back,
                        icon: Icons.view_agenda_outlined,
                        tip: 'Back',
                        size: 46,
                      ),
                      SizedBox(width: 12),
                      _Button(
                        bit: PadBit.guide,
                        icon: Icons.radio_button_checked,
                        tip: 'Guide',
                        size: 54,
                      ),
                      SizedBox(width: 12),
                      _Button(
                        bit: PadBit.start,
                        icon: Icons.menu,
                        tip: 'Start',
                        size: 46,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                const FittedBox(
                  child: Row(
                    children: [
                      _Button(bit: PadBit.ls, label: 'LS', size: 42),
                      SizedBox(width: 22),
                      _Button(bit: PadBit.rs, label: 'RS', size: 42),
                    ],
                  ),
                ),
                const Spacer(),
              ],
            ),
          ),
          const Expanded(flex: 5, child: _Side(left: false)),
        ],
      ),
    );
  }
}

/// One half of the pad: shoulders on top, then a stick and the d-pad (left)
/// or the face buttons and a stick (right), staggered as on an Xbox pad.
class _Side extends StatelessWidget {
  const _Side({required this.left});
  final bool left;
  @override
  Widget build(BuildContext context) {
    final shoulders = [
      Expanded(child: _Trigger(left: left)),
      const SizedBox(width: 8),
      Expanded(
        child: _Button(
          bit: left ? PadBit.lb : PadBit.rb,
          label: left ? 'LB' : 'RB',
          wide: true,
        ),
      ),
    ];
    return Column(
      children: [
        SizedBox(
          height: 46,
          child: Row(children: left ? shoulders : shoulders.reversed.toList()),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) {
              final big = math.min(c.maxWidth * .6, c.maxHeight * .62);
              final small = math.min(c.maxWidth * .46, c.maxHeight * .5);
              final top = left
                  ? _Stick(left: true, size: big)
                  : _Face(size: big);
              final bottom = left
                  ? _DPad(size: small)
                  : _Stick(left: false, size: small);
              return Stack(
                children: [
                  Positioned(
                    top: 0,
                    left: left ? c.maxWidth * .03 : null,
                    right: left ? null : c.maxWidth * .03,
                    child: top,
                  ),
                  Positioned(
                    bottom: 0,
                    right: left ? c.maxWidth * .03 : null,
                    left: left ? null : c.maxWidth * .03,
                    child: bottom,
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Raw pointers, not gestures: every control must work while other fingers
/// are down elsewhere, which the gesture arena would not allow.
mixin _Pointers<T extends StatefulWidget> on State<T> {
  final pts = <int, Offset>{};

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
    this.label,
    this.icon,
    this.tip,
    this.size = 48,
    this.wide = false,
  });
  final int bit;
  final String? label, tip;
  final IconData? icon;
  final double size;
  final bool wide;
  @override
  State<_Button> createState() => _ButtonState();
}

class _ButtonState extends State<_Button> with _Pointers {
  late final PadController _pad;

  @override
  void initState() {
    super.initState();
    _pad = context.read<PadController>();
  }

  bool _down = false;

  @override
  void changed() {
    final down = pts.isNotEmpty;
    if (down == _down) return;
    if (down) tick(context);
    setState(() => _down = down);
    _pad.hold(this, down ? widget.bit : 0);
  }

  @override
  void dispose() {
    _pad.hold(this, 0);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final fg = _down ? p.onPrimary : p.on;
    final body = AnimatedContainer(
      duration: const Duration(milliseconds: 60),
      width: widget.wide ? null : widget.size,
      height: widget.wide ? null : widget.size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _down ? p.primary : p.low,
        shape: widget.wide ? BoxShape.rectangle : BoxShape.circle,
        borderRadius: widget.wide ? BorderRadius.circular(10) : null,
        border: Border.all(color: _down ? p.primary : p.outline),
      ),
      child: widget.icon != null
          ? Icon(widget.icon, size: widget.size * .42, color: fg)
          : Text(
              widget.label ?? '',
              style: TextStyle(
                fontFamily: display,
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: fg,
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
  const _Trigger({required this.left});
  final bool left;
  @override
  State<_Trigger> createState() => _TriggerState();
}

class _TriggerState extends State<_Trigger> with _Pointers {
  late final PadController _pad;

  @override
  void initState() {
    super.initState();
    _pad = context.read<PadController>();
  }

  bool _down = false;

  @override
  void changed() {
    final down = pts.isNotEmpty;
    if (down == _down) return;
    if (down) tick(context);
    setState(() => _down = down);
    _pad.trigger(left: widget.left, down: down);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Semantics(
      button: true,
      label: widget.left ? 'Left trigger' : 'Right trigger',
      child: pointers(
        AnimatedContainer(
          duration: const Duration(milliseconds: 60),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _down ? p.primary : p.low,
            borderRadius: BorderRadius.vertical(
              top: const Radius.circular(18),
              bottom: const Radius.circular(8),
            ),
            border: Border.all(color: _down ? p.primary : p.outline),
          ),
          child: Text(
            widget.left ? 'LT' : 'RT',
            style: TextStyle(
              fontFamily: display,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: _down ? p.onPrimary : p.on,
            ),
          ),
        ),
      ),
    );
  }
}

/// An analog stick: the first finger down drives it, from the centre of the
/// base; the knob follows, clamped to the rim.
class _Stick extends StatefulWidget {
  const _Stick({required this.left, required this.size});
  final bool left;
  final double size;
  @override
  State<_Stick> createState() => _StickState();
}

class _StickState extends State<_Stick> with _Pointers {
  late final PadController _pad;

  @override
  void initState() {
    super.initState();
    _pad = context.read<PadController>();
  }

  Offset _v = Offset.zero;

  @override
  void changed() {
    final r = widget.size / 2;
    final at = pts.values.firstOrNull;
    var v = at == null ? Offset.zero : (at - Offset(r, r)) / (r * .78);
    if (v.distance > 1) v /= v.distance;
    if (v == _v) return;
    setState(() => _v = v);
    _pad.stick(left: widget.left, x: v.dx, y: v.dy);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final s = widget.size;
    final knob = s * .44;
    final on = pts.isNotEmpty;
    return Semantics(
      label: widget.left ? 'Left stick' : 'Right stick',
      child: pointers(
        SizedBox.square(
          dimension: s,
          child: Stack(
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
                left: (s - knob) / 2 + _v.dx * (s - knob) / 2,
                top: (s - knob) / 2 + _v.dy * (s - knob) / 2,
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
  late final PadController _pad;

  @override
  void initState() {
    super.initState();
    _pad = context.read<PadController>();
  }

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
    _pad.hold(this, bits);
  }

  @override
  void dispose() {
    _pad.hold(this, 0);
    super.dispose();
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
          child: Icon(icon, color: on ? p.onPrimary : p.onVar),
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
  late final PadController _pad;

  @override
  void initState() {
    super.initState();
    _pad = context.read<PadController>();
  }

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
    _pad.hold(this, bits);
  }

  @override
  void dispose() {
    _pad.hold(this, 0);
    super.dispose();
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

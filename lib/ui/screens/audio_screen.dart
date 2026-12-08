import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../blocs/deck_bloc.dart';
import '../../data/models.dart';
import '../palette.dart';
import '../widgets.dart';

class AudioScreen extends StatelessWidget {
  const AudioScreen({super.key, required this.wide});
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final player = Panel(
      child: Column(
        children: [
          _PlayerPager(maxArt: wide ? 150 : 250),
          const SizedBox(height: 14),
          const _TrackTitle(),
          const SizedBox(height: 6),
          const SeekBar(),
          const SizedBox(height: 4),
          const Transport(),
        ],
      ),
    );
    const devices = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel('Output'),
        _Devices(source: false),
        SizedBox(height: 14),
        SectionLabel('Input'),
        _Devices(source: true),
        _Recording(),
        _LegacyMutes(),
      ],
    );
    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(10),
              child: player,
            ),
          ),
          const Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(10),
              child: devices,
            ),
          ),
        ],
      );
    }
    return PageBody(children: [player, devices]);
  }
}

/// Cover art, one page per player: swipe to switch which one the deck drives.
class _PlayerPager extends StatefulWidget {
  const _PlayerPager({required this.maxArt});
  final double maxArt;
  @override
  State<_PlayerPager> createState() => _PlayerPagerState();
}

class _PlayerPagerState extends State<_PlayerPager> {
  late final PageController _pages = PageController(initialPage: _index());

  /// While the pager animates to follow the rig, page changes aren't choices.
  bool _following = false;

  int _index([AudioInfo? a]) {
    a ??= context.read<DeckBloc>().state.audio;
    final i = a.players.indexWhere((p) => p.name == a!.nowPlaying.player);
    return math.max(i, 0);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _follow(AudioInfo a) async {
    if (!_pages.hasClients || a.players.length < 2) return;
    final i = _index(a);
    final at = _pages.page;
    // Never fight a finger that is on the pager.
    if (at == null || at != at.roundToDouble() || at.round() == i) return;
    _following = true;
    await _pages.animateToPage(
      i,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
    _following = false;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final a = context.select((DeckBloc b) => b.state.audio);
    final players = a.players.isEmpty
        ? [
            PlayerInfo(
              a.nowPlaying.player,
              a.nowPlaying.status,
              a.nowPlaying.title,
              a.nowPlaying.artKey,
            ),
          ]
        : a.players;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _follow(a);
    });
    return LayoutBuilder(
      builder: (context, c) {
        final side = math.min(c.maxWidth, widget.maxArt);
        return Column(
          children: [
            SizedBox(
              height: side,
              child: PageView.builder(
                controller: _pages,
                itemCount: players.length,
                onPageChanged: (i) {
                  if (_following || a.players.isEmpty) return;
                  tick(context);
                  context.read<DeckBloc>().add(PlayerSelected(players[i].name));
                },
                itemBuilder: (_, i) => Center(
                  child: ArtImage(size: side, artKey: players[i].artKey),
                ),
              ),
            ),
            if (players.length > 1) ...[
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final (i, pl) in players.indexed)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _pages.animateToPage(
                        i,
                        duration: const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          width: pl.name == a.nowPlaying.player ? 18 : 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: pl.name == a.nowPlaying.player
                                ? p.primary
                                : p.outline,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        );
      },
    );
  }
}

class _TrackTitle extends StatelessWidget {
  const _TrackTitle();
  @override
  Widget build(BuildContext context) {
    final np = context.select((DeckBloc b) => b.state.audio.nowPlaying);
    final p = context.pal;
    final sub = [
      if (np.player.isNotEmpty) np.playerLabel,
      if (np.status.isNotEmpty && np.hasTrack) np.status.toLowerCase(),
    ].join(' · ');
    return Column(
      children: [
        SizedBox(
          height: 42,
          child: Center(
            child: Text(
              np.hasTrack ? np.title : 'Nothing playing',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                height: 1.35,
                fontWeight: FontWeight.w500,
                color: np.hasTrack ? p.on : p.onVar,
              ),
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          sub.isEmpty ? ' ' : sub,
          style: TextStyle(fontSize: 12, color: p.onVar),
        ),
      ],
    );
  }
}

/// A device row that is also its volume slider: drag sideways to change the
/// level, tap to make it the default, tap the icon to mute.
class _Devices extends StatelessWidget {
  const _Devices({required this.source});
  final bool source;
  @override
  Widget build(BuildContext context) {
    final list = context.select(
      (DeckBloc b) => source ? b.state.audio.sources : b.state.audio.sinks,
    );
    if (list.isEmpty) return const EmptyNote('No devices');
    return Column(
      children: [
        for (final d in list)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _DeviceSlider(d, source: source, key: ValueKey(d.id)),
          ),
      ],
    );
  }
}

class _DeviceSlider extends StatefulWidget {
  const _DeviceSlider(this.d, {super.key, required this.source});
  final AudioDevice d;
  final bool source;
  @override
  State<_DeviceSlider> createState() => _DeviceSliderState();
}

class _DeviceSliderState extends State<_DeviceSlider> {
  /// Full row width is 100 %; dragging is relative, so a touch never jumps.
  static const _span = 100.0;
  double? _drag;
  int _lastSent = -1;

  void _set(int v) {
    if (v == _lastSent) return;
    if ((v == 0 || v == 100) && _lastSent != -1) tick(context);
    _lastSent = v;
    context.read<DeckBloc>().add(DeviceVolumeSet(widget.d.id, v));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final d = widget.d;
    final vol = d.volume;
    final shown = _drag?.round() ?? vol;
    final fill = shown == null ? 0.0 : (shown / _span).clamp(0.0, 1.0);
    final hot = shown != null && shown > 100;
    final barColor = d.muted
        ? p.onVar.withValues(alpha: .14)
        : (hot ? p.secondary : p.primary).withValues(
            alpha: d.active ? .22 : .14,
          );
    final icon = widget.source
        ? (d.muted ? Icons.mic_off : Icons.mic)
        : (d.muted ? Icons.volume_off : Icons.volume_up);

    return LayoutBuilder(
      builder: (context, c) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: d.active
            ? null
            : () {
                tick(context);
                context.read<DeckBloc>().add(
                  DeviceSelected(d.id, source: widget.source),
                );
              },
        onHorizontalDragStart: vol == null
            ? null
            : (_) => setState(() {
                _drag = vol.toDouble();
                _lastSent = -1;
              }),
        onHorizontalDragUpdate: vol == null
            ? null
            : (e) {
                final next = (_drag! + e.delta.dx / c.maxWidth * _span).clamp(
                  0.0,
                  150.0,
                );
                setState(() => _drag = next);
                _set(next.round());
              },
        onHorizontalDragEnd: vol == null
            ? null
            : (_) => setState(() => _drag = null),
        onHorizontalDragCancel: () => setState(() => _drag = null),
        child: Semantics(
          slider: vol != null,
          value: vol == null ? null : '$vol%',
          selected: d.active,
          label: d.name,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: 58,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: p.low,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: d.active ? p.primary : p.outline,
                width: d.active ? 1.4 : 1,
              ),
            ),
            child: Stack(
              children: [
                Positioned.fill(
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: fill,
                    child: AnimatedContainer(
                      duration: Duration(milliseconds: _drag == null ? 180 : 0),
                      decoration: BoxDecoration(
                        color: barColor,
                        border: fill > 0 && fill < 1
                            ? Border(
                                right: BorderSide(
                                  color: d.muted
                                      ? p.onVar
                                      : (hot ? p.secondary : p.primary),
                                  width: 2,
                                ),
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    if (vol != null)
                      IconButton(
                        tooltip: d.muted ? 'Unmute' : 'Mute',
                        onPressed: () {
                          tick(context);
                          context.read<DeckBloc>().add(DeviceMuteToggled(d.id));
                        },
                        icon: Icon(
                          icon,
                          size: 20,
                          color: d.muted
                              ? Palette.danger
                              : (d.active ? p.primary : p.onVar),
                        ),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Icon(
                          Icons.circle,
                          size: 9,
                          color: d.active ? p.primary : p.outline,
                        ),
                      ),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            d.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: d.active ? p.on : p.onVar,
                            ),
                          ),
                          if (d.active)
                            Text(
                              'DEFAULT',
                              style: TextStyle(
                                fontSize: 10,
                                letterSpacing: 1.2,
                                color: p.primary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (shown != null)
                      Padding(
                        padding: const EdgeInsets.only(left: 8, right: 14),
                        child: Text(
                          d.muted ? 'muted' : '$shown%',
                          style: TextStyle(
                            fontSize: 12,
                            color: d.muted
                                ? Palette.danger
                                : (hot ? p.secondary : p.onVar),
                          ),
                        ),
                      )
                    else
                      const SizedBox(width: 14),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Apps currently reading a microphone.
class _Recording extends StatelessWidget {
  const _Recording();
  @override
  Widget build(BuildContext context) {
    final apps = context.select((DeckBloc b) => b.state.audio.recording);
    if (apps.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 2, left: 2),
      child: Row(
        children: [
          const Icon(
            Icons.fiber_manual_record,
            size: 10,
            color: Palette.danger,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'In use by ${apps.join(', ')}',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: context.pal.onVar),
            ),
          ),
        ],
      ),
    );
  }
}

/// Older rigs don't report device levels, so the rows can't mute: keep the
/// plain buttons for them.
class _LegacyMutes extends StatelessWidget {
  const _LegacyMutes();
  @override
  Widget build(BuildContext context) {
    final a = context.select((DeckBloc b) => b.state.audio);
    final levels = [...a.sinks, ...a.sources].any((d) => d.volume != null);
    if (levels) return const SizedBox.shrink();
    final b = context.read<DeckBloc>();
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        children: [
          const VolumeBar(),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: DeckButton(
                  a.micMuted ? 'Mic muted' : 'Mic on',
                  icon: a.micMuted ? Icons.mic_off : Icons.mic,
                  tone: a.micMuted ? Tone.danger : Tone.normal,
                  onTap: () => b.add(const MuteToggled(mic: true)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DeckButton(
                  a.sinkMuted ? 'Speaker muted' : 'Speaker on',
                  icon: a.sinkMuted ? Icons.volume_off : Icons.volume_up,
                  tone: a.sinkMuted ? Tone.danger : Tone.normal,
                  onTap: () => b.add(const MuteToggled()),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class ArtImage extends StatelessWidget {
  const ArtImage({super.key, required this.size, this.artKey});
  final double size;

  /// Art of a particular player; defaults to the one playing.
  final String? artKey;
  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final current = context.select(
      (DeckBloc b) => b.state.audio.nowPlaying.artKey,
    );
    final key = artKey ?? current;
    final c = context.read<DeckBloc>().repo.client;
    final empty = Center(
      child: Icon(Icons.graphic_eq, size: size * .3, color: p.outline),
    );
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: p.low,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.outline),
      ),
      child: key.isEmpty
          ? empty
          : Image.network(
              c.url('/media/art', {'k': key}).toString(),
              headers: c.authHeaders,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => empty,
            ),
    );
  }
}

class Transport extends StatelessWidget {
  const Transport({super.key, this.compact = false});
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final b = context.read<DeckBloc>();
    final (playing, has) = context.select(
      (DeckBloc b) => (
        b.state.audio.nowPlaying.playing,
        b.state.audio.nowPlaying.player.isNotEmpty,
      ),
    );
    Widget btn(String tip, IconData i, String action, {bool main = false}) =>
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Semantics(
              label: tip,
              child: DeckButton(
                null,
                icon: i,
                selected: main,
                height: compact ? 44 : 52,
                onTap: has ? () => b.add(MediaPressed(action)) : null,
              ),
            ),
          ),
        );
    return Row(
      children: [
        btn('Previous', Icons.skip_previous, 'previous'),
        btn(
          playing ? 'Pause' : 'Play',
          playing ? Icons.pause : Icons.play_arrow,
          'play-pause',
          main: true,
        ),
        btn('Next', Icons.skip_next, 'next'),
      ],
    );
  }
}

class VolumeBar extends StatelessWidget {
  const VolumeBar({super.key});
  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final b = context.read<DeckBloc>();
    final (v, muted) = context.select(
      (DeckBloc b) => (b.state.volume, b.state.audio.sinkMuted),
    );
    return Row(
      children: [
        IconButton(
          tooltip: muted ? 'Unmute' : 'Mute',
          onPressed: () => b.add(const MuteToggled()),
          icon: Icon(
            muted ? Icons.volume_off : Icons.volume_up,
            color: muted ? Palette.danger : p.on,
          ),
        ),
        Expanded(
          child: Slider(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
            value: (v ?? 0).clamp(0, 150).toDouble(),
            max: 150,
            onChanged: v == null ? null : (x) => b.add(VolumeSet(x.round())),
          ),
        ),
        SizedBox(
          width: 42,
          child: Text(
            v == null ? '—' : '$v%',
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 12, color: p.onVar),
          ),
        ),
      ],
    );
  }
}

class SeekBar extends StatefulWidget {
  const SeekBar({super.key});
  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double? _drag;
  late int _base;
  late DateTime _at;
  late bool _running;
  DateTime _holdUntil = DateTime(0);
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _sync(context.read<DeckBloc>().state.audio.nowPlaying);
    // Frames arrive every couple of seconds; tick between them.
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted && _running && _drag == null) setState(() {});
    });
  }

  void _sync(NowPlaying np) {
    _base = np.positionUs ?? 0;
    _at = DateTime.now();
    _running = np.playing;
  }

  int get _now =>
      _base + (_running ? DateTime.now().difference(_at).inMicroseconds : 0);

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  static String fmt(int us) {
    final s = us ~/ 1000000;
    final h = s ~/ 3600, m = s % 3600 ~/ 60;
    final ss = (s % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return BlocConsumer<DeckBloc, DeckState>(
      listenWhen: (a, b) => a.audio.nowPlaying != b.audio.nowPlaying,
      listener: (_, s) {
        final np = s.audio.nowPlaying;
        if (DateTime.now().isBefore(_holdUntil)) return;
        // Only play/pause changed here: carry on from where the bar is.
        if (np.positionUs == null && np.durationUs == null) return;
        setState(() {
          final same = np.positionUs == _base && np.playing != _running;
          if (same) {
            _base = _now;
            _at = DateTime.now();
            _running = np.playing;
          } else {
            _sync(np);
          }
        });
      },
      buildWhen: (a, b) => a.audio.nowPlaying != b.audio.nowPlaying,
      builder: (context, s) {
        final np = s.audio.nowPlaying;
        final style = TextStyle(fontSize: 12, color: p.onVar);
        final dur = np.durationUs ?? 0;
        final pos = np.seekable ? (_drag?.round() ?? _now.clamp(0, dur)) : 0;
        return Row(
          children: [
            SizedBox(
              width: 44,
              child: Text(np.seekable ? fmt(pos) : '--:--', style: style),
            ),
            Expanded(
              child: Slider(
                value: np.seekable ? pos.toDouble() : 0,
                max: np.seekable ? dur.toDouble() : 1,
                onChanged: np.seekable
                    ? (v) => setState(() => _drag = v)
                    : null,
                onChangeEnd: np.seekable
                    ? (v) {
                        setState(() {
                          _drag = null;
                          _base = v.round();
                          _at = DateTime.now();
                          _holdUntil = _at.add(
                            const Duration(milliseconds: 2500),
                          );
                        });
                        context.read<DeckBloc>().add(SeekRequested(v.round()));
                      }
                    : null,
              ),
            ),
            SizedBox(
              width: 44,
              child: Text(
                np.seekable ? fmt(dur) : '--:--',
                textAlign: TextAlign.right,
                style: style,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Bottom strip on the phone deck: what's on, volume and play/pause.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});
  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final np = context.select((DeckBloc b) => b.state.audio.nowPlaying);
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 4, 8, 4),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.outline)),
      ),
      child: Column(
        children: [
          const VolumeBar(),
          if (np.hasTrack)
            Row(
              children: [
                const SizedBox(width: 6),
                const ArtImage(size: 40),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    np.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: p.on),
                  ),
                ),
                const SizedBox(width: 160, child: Transport(compact: true)),
              ],
            ),
        ],
      ),
    );
  }
}

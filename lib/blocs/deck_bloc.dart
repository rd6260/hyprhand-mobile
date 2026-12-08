import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import '../data/deck_repository.dart';
import '../data/deck_socket.dart';
import '../data/hypr_client.dart';
import '../data/models.dart';
import 'notice_cubit.dart';

sealed class DeckEvent {
  const DeckEvent();
}

class DeckResumed extends DeckEvent {
  const DeckResumed();
}

class DeckPaused extends DeckEvent {
  const DeckPaused();
}

class _Frame extends DeckEvent {
  const _Frame(this.frame);
  final DeckFrame frame;
}

class _LinkChanged extends DeckEvent {
  const _LinkChanged(this.link);
  final Link link;
}

class _HoldExpired extends DeckEvent {
  const _HoldExpired(this.key, this.seq);
  final String key;
  final int seq;
}

class WorkspaceFocused extends DeckEvent {
  const WorkspaceFocused(this.id);
  final int id;
}

class WindowFocused extends DeckEvent {
  const WindowFocused(this.address);
  final String address;
}

class WindowMoved extends DeckEvent {
  const WindowMoved(this.address, this.workspace);
  final String address;
  final int workspace;
}

class DpmsSet extends DeckEvent {
  const DpmsSet(this.monitor, this.on);
  final String monitor;
  final bool on;
}

class BrightnessRequested extends DeckEvent {
  const BrightnessRequested();
}

class BrightnessSet extends DeckEvent {
  const BrightnessSet(this.monitor, this.pct);
  final String monitor;
  final int pct;
}

class VolumeSet extends DeckEvent {
  const VolumeSet(this.pct);
  final int pct;
}

class VolumeNudged extends DeckEvent {
  const VolumeNudged(this.delta);
  final int delta;
}

class MuteToggled extends DeckEvent {
  const MuteToggled({this.mic = false});
  final bool mic;
}

class DeviceSelected extends DeckEvent {
  const DeviceSelected(this.id, {this.source = false});
  final int id;
  final bool source;
}

/// Volume of one output or input, not only the default output.
class DeviceVolumeSet extends DeckEvent {
  const DeviceVolumeSet(this.id, this.pct);
  final int id;
  final int pct;
}

class DeviceMuteToggled extends DeckEvent {
  const DeviceMuteToggled(this.id);
  final int id;
}

/// Makes [name] the player the deck shows and controls.
class PlayerSelected extends DeckEvent {
  const PlayerSelected(this.name);
  final String name;
}

class MediaPressed extends DeckEvent {
  const MediaPressed(this.action);
  final String action;
}

class SeekRequested extends DeckEvent {
  const SeekRequested(this.positionUs);
  final int positionUs;
}

class ContextKeyPressed extends DeckEvent {
  const ContextKeyPressed(this.cls, this.control);
  final String cls;
  final ContextControl control;
}

class ContextReloaded extends DeckEvent {
  const ContextReloaded();
}

class LockRequested extends DeckEvent {
  const LockRequested();
}

class ProcessKilled extends DeckEvent {
  const ProcessKilled(this.proc);
  final Proc proc;
}

class DeckState extends Equatable {
  const DeckState({
    this.frame = const DeckFrame(),
    this.link = Link.connecting,
    this.hasFrame = false,
    this.brightness = const {},
    this.holds = const {},
    this.context = const ContextConfig(),
  });
  final DeckFrame frame;
  final Link link;
  final bool hasFrame;
  final Map<String, int> brightness;
  final ContextConfig context;

  /// Values chosen here, shown until the rig has had time to report them:
  /// `volume` (default output), `vol:<id>`, `mute:<id>`, `default:sink`,
  /// `default:source`, `player`, `status` ((player, status)).
  final Map<String, Object> holds;

  int? get volume => audio.volume;

  /// The rig's audio with [holds] applied.
  AudioInfo get audio {
    final a = frame.audio;
    if (holds.isEmpty) return a;
    final master = holds['volume'] as int?;
    List<AudioDevice> devices(List<AudioDevice> l, String kind) {
      final def = holds['default:$kind'] as int?;
      return [
        for (final d in l)
          d.copyWith(
            active: def == null ? d.active : d.id == def,
            volume: holds['vol:${d.id}'] as int?,
            muted: holds['mute:${d.id}'] as bool?,
          ),
      ];
    }

    var sinks = devices(a.sinks, 'sink');
    final sources = devices(a.sources, 'source');
    if (master != null) {
      sinks = [
        for (final d in sinks) d.active ? d.copyWith(volume: master) : d,
      ];
    }
    AudioDevice? def(List<AudioDevice> l) =>
        l.where((d) => d.active).firstOrNull;
    final sink = def(sinks), source = def(sources);

    var np = a.nowPlaying;
    final player = holds['player'] as String?;
    if (player != null && player != np.player) {
      final info = a.players.where((x) => x.name == player).firstOrNull;
      if (info != null) {
        np = NowPlaying(
          status: info.status,
          title: info.title,
          player: info.name,
          artKey: info.artKey,
        );
      }
    }
    final status = holds['status'] as (String, String)?;
    if (status != null && status.$1 == np.player) np = np.withStatus(status.$2);

    return a.copyWith(
      volume: master ?? sink?.volume ?? a.volume,
      sinkMuted: sink != null && holds.containsKey('mute:${sink.id}')
          ? sink.muted
          : null,
      micMuted: source != null && holds.containsKey('mute:${source.id}')
          ? source.muted
          : null,
      sinks: sinks,
      sources: sources,
      nowPlaying: np,
    );
  }

  DeckState copyWith({
    DeckFrame? frame,
    Link? link,
    bool? hasFrame,
    Map<String, int>? brightness,
    Map<String, Object>? holds,
    ContextConfig? context,
  }) => DeckState(
    frame: frame ?? this.frame,
    link: link ?? this.link,
    hasFrame: hasFrame ?? this.hasFrame,
    brightness: brightness ?? this.brightness,
    holds: holds ?? this.holds,
    context: context ?? this.context,
  );

  @override
  List<Object?> get props => [
    frame,
    link,
    hasFrame,
    brightness,
    holds,
    context,
  ];
}

class DeckBloc extends Bloc<DeckEvent, DeckState> {
  DeckBloc(this.repo, this._notices) : super(const DeckState()) {
    on<DeckResumed>((_, _) {
      repo.start();
      repo.retryNow();
    });
    on<DeckPaused>((_, _) => repo.pause());
    on<_Frame>(
      (e, emit) => emit(state.copyWith(frame: e.frame, hasFrame: true)),
    );
    on<_LinkChanged>((e, emit) {
      emit(state.copyWith(link: e.link));
      if (e.link == Link.online) {
        add(const ContextReloaded());
        add(const BrightnessRequested());
      }
    });
    on<_HoldExpired>((e, emit) {
      if (_holdSeqs[e.key] != e.seq) return;
      _holdTimers.remove(e.key);
      emit(state.copyWith(holds: {...state.holds}..remove(e.key)));
    });

    on<WorkspaceFocused>((e, _) => _do('/hypr/workspace', {'id': e.id}));
    on<WindowFocused>((e, _) => _do('/hypr/focus', {'address': e.address}));
    on<WindowMoved>(
      (e, _) =>
          _do('/hypr/move', {'address': e.address, 'workspace': e.workspace}),
    );
    on<DpmsSet>(
      (e, _) => _do('/hypr/dpms', {'monitor': e.monitor, 'on': e.on}),
    );

    on<BrightnessRequested>((_, emit) async {
      try {
        // ddcutil probing is slow the first time
        final j = await _c.getJson(
          '/brightness',
          timeout: const Duration(seconds: 45),
        );
        emit(
          state.copyWith(
            brightness: {
              for (final m in (j as Map).entries)
                '${m.key}': (m.value as num).toInt(),
            },
          ),
        );
      } on ApiException {
        // sliders simply stay hidden
      }
    });
    on<BrightnessSet>((e, emit) async {
      emit(state.copyWith(brightness: {...state.brightness, e.monitor: e.pct}));
      await _do('/brightness', {'monitor': e.monitor, 'pct': e.pct});
    });

    on<VolumeSet>((e, emit) => _setVolume(e.pct, emit));
    on<VolumeNudged>((e, emit) async {
      final v = state.volume;
      if (v != null) await _setVolume(v + e.delta, emit);
    });
    on<MuteToggled>((e, emit) async {
      final a = state.audio;
      final d = (e.mic ? a.sources : a.sinks).where((d) => d.active);
      if (d.isNotEmpty) {
        _hold('mute:${d.first.id}', !(e.mic ? a.micMuted : a.sinkMuted), emit);
      }
      await _do('/audio/mute', {'target': e.mic ? 'mic' : 'sink'});
    });
    on<DeviceSelected>((e, emit) async {
      _hold(e.source ? 'default:source' : 'default:sink', e.id, emit);
      await _do(e.source ? '/audio/source' : '/audio/sink', {'id': e.id});
    });
    on<DeviceVolumeSet>((e, emit) async {
      final v = e.pct.clamp(0, 150);
      final d = state.audio.sinks.where((d) => d.id == e.id).firstOrNull;
      // The default output is also the deck's volume slider: keep them as one.
      if (d != null && d.active) return await _setVolume(v, emit);
      _hold('vol:${e.id}', v, emit, _volumeHold);
      await _latest('vol:${e.id}', '/audio/device/volume', {
        'id': e.id,
        'pct': v,
      });
    });
    on<DeviceMuteToggled>((e, emit) async {
      final a = state.audio;
      final d = [...a.sinks, ...a.sources].where((d) => d.id == e.id);
      if (d.isEmpty) return;
      _hold('mute:${e.id}', !d.first.muted, emit);
      await _do('/audio/device/mute', {'id': e.id});
    });
    on<PlayerSelected>((e, emit) async {
      if (state.audio.nowPlaying.player == e.name) return;
      _hold('player', e.name, emit);
      await _do('/media/player', {'name': e.name});
    });
    on<MediaPressed>((e, emit) async {
      final np = state.audio.nowPlaying;
      if (e.action == 'play-pause' && np.hasTrack) {
        _hold('status', (np.player, np.playing ? 'Paused' : 'Playing'), emit);
      }
      await _do('/media/${e.action}');
    });
    on<SeekRequested>(
      (e, _) => _do('/media/seek', {'position_us': e.positionUs}),
    );

    on<ContextReloaded>((_, emit) async {
      try {
        final j = await _c.getJson('/context');
        emit(
          state.copyWith(context: ContextConfig.fromJson((j as Map).cast())),
        );
      } on ApiException {
        // strip stays as it was
      }
    });
    on<ContextKeyPressed>(
      (e, _) => _do('/context/key', {
        'cls': e.cls,
        'key': e.control.key,
        'mods': e.control.mods,
      }),
    );
    on<LockRequested>((_, _) async {
      if (await _do('/sys/lock')) _notices.info('Rig locked');
    });
    on<ProcessKilled>((e, _) async {
      if (await _do('/sys/kill', {'pid': e.proc.pid})) {
        _notices.info('Sent SIGTERM to ${e.proc.name}');
      }
    });

    _subs = [
      repo.frames.listen((f) => add(_Frame(f))),
      repo.links.listen((l) => add(_LinkChanged(l))),
    ];
  }

  final DeckRepository repo;
  final NoticeCubit _notices;
  HyprClient get _c => repo.client;
  late final List<StreamSubscription<Object>> _subs;

  static const _volumeHold = Duration(milliseconds: 3500);
  final _holdSeqs = <String, int>{};
  final _holdTimers = <String, Timer>{};
  final _next = <String, (String, Object)>{};
  final _sending = <String>{};

  /// Shows [value] for [key] until the rig has had [d] to report it.
  void _hold(
    String key,
    Object value,
    Emitter<DeckState> emit, [
    Duration d = const Duration(milliseconds: 2500),
  ]) {
    emit(state.copyWith(holds: {...state.holds, key: value}));
    final seq = (_holdSeqs[key] ?? 0) + 1;
    _holdSeqs[key] = seq;
    _holdTimers[key]?.cancel();
    _holdTimers[key] = Timer(d, () {
      if (!isClosed) add(_HoldExpired(key, seq));
    });
  }

  /// Latest-wins per [key]: a drag produces many values but only one
  /// request in flight.
  Future<void> _latest(String key, String path, Object body) async {
    _next[key] = (path, body);
    if (!_sending.add(key)) return;
    try {
      for (var n = _next.remove(key); n != null; n = _next.remove(key)) {
        await _do(n.$1, n.$2);
      }
    } finally {
      _sending.remove(key);
    }
  }

  Future<bool> _do(String path, [Object? body]) async {
    try {
      await _c.call(path, body);
      return true;
    } on ApiException catch (e) {
      _notices.error(e);
      return false;
    }
  }

  Future<void> _setVolume(int pct, Emitter<DeckState> emit) {
    final v = pct.clamp(0, 150);
    _hold('volume', v, emit, _volumeHold);
    return _latest('volume', '/audio/volume', {'pct': v});
  }

  @override
  Future<void> close() async {
    for (final t in _holdTimers.values) {
      t.cancel();
    }
    for (final s in _subs) {
      await s.cancel();
    }
    repo.dispose();
    return super.close();
  }
}

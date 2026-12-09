import 'dart:convert';

import 'package:equatable/equatable.dart';

/// A file on its way between the phone and the rig. The transfer service in
/// Transfers.kt owns these; the app only shows and steers them.
class Transfer extends Equatable {
  const Transfer({
    required this.id,
    required this.up,
    required this.name,
    required this.size,
    this.done = 0,
    this.state = 'queued',
    this.error,
    this.saved,
    this.rate = 0,
  });

  factory Transfer.fromJson(Map j) => Transfer(
    id: '${j['id']}',
    up: j['up'] == true,
    name: '${j['name'] ?? 'file'}',
    size: (j['size'] as num?)?.toInt() ?? 0,
    done: (j['done'] as num?)?.toInt() ?? 0,
    state: '${j['state'] ?? 'queued'}',
    error: j['error'] as String?,
    saved: j['saved'] as String?,
    rate: (j['rate'] as num?)?.toDouble() ?? 0,
  );

  static List<Transfer> parseList(Object? raw) {
    try {
      final list = raw is String ? jsonDecode(raw) : raw;
      return [
        for (final m in (list as List).whereType<Map>()) Transfer.fromJson(m),
      ];
    } catch (_) {
      return const [];
    }
  }

  final String id, name, state;

  /// Phone → rig.
  final bool up;
  final int size, done;
  final String? error;

  /// Up: the name the rig saved it under.
  final String? saved;

  /// Bytes per second.
  final double rate;

  bool get finished =>
      state == 'done' || state == 'failed' || state == 'cancelled';
  bool get paused => state == 'paused';
  bool get canPause =>
      state == 'active' || state == 'queued' || state == 'waiting';
  bool get canResume => state == 'paused' || state == 'failed';
  double get progress => size == 0 ? (finished ? 1 : 0) : done / size;

  /// Seconds left at the current speed.
  int? get eta =>
      state == 'active' && rate > 0 ? ((size - done) / rate).ceil() : null;

  @override
  List<Object?> get props => [
    id,
    up,
    name,
    size,
    done,
    state,
    error,
    saved,
    rate,
  ];
}

String humanBytes(num n) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = n.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return i == 0 ? '${n.round()} B' : '${v.toStringAsFixed(1)} ${units[i]}';
}

String humanEta(int s) => s < 60
    ? '${s}s'
    : s < 3600
    ? '${s ~/ 60}m ${s % 60}s'
    : '${s ~/ 3600}h ${s ~/ 60 % 60}m';

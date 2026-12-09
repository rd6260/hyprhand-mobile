import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import '../data/native.dart';
import '../data/transfers.dart';

class TransfersState extends Equatable {
  const TransfersState({this.items = const [], this.listening = false});
  final List<Transfer> items;

  /// Check the rig for files every 15 minutes with the app closed.
  final bool listening;

  int get active => items.where((t) => !t.finished && !t.paused).length;

  @override
  List<Object?> get props => [items, listening];
}

/// Mirrors the native transfer service, which keeps going with the app closed.
class TransfersCubit extends Cubit<TransfersState> {
  TransfersCubit(this._native) : super(const TransfersState()) {
    _sub = _native.transfers.listen(
      (l) => emit(TransfersState(items: l, listening: state.listening)),
    );
    _load();
  }
  final Native _native;
  late final StreamSubscription<List<Transfer>> _sub;

  Future<void> _load() async {
    final items = await _native.transferList();
    final listening = await _native.transferListening();
    if (!isClosed) emit(TransfersState(items: items, listening: listening));
    // The app is open: fetch what the rig sent, and retry what stalled.
    await poll();
  }

  /// Opens the picker; returns how many files were queued.
  Future<int> pick() => _native.transferPick();
  Future<int> send(List<PickedFile> files) => _native.transferSend(files);

  Future<void> pause([String? id]) => _native.transferCommand('Pause', id);
  Future<void> resume([String? id]) => _native.transferCommand('Resume', id);
  Future<void> cancel(String id) => _native.transferCommand('Cancel', id);
  Future<void> clearFinished() => _native.transferCommand('Clear');

  /// The rig has queued something (`hyprhand send`): fetch it now.
  Future<void> poll() => _native.transferCommand('Poll');

  Future<void> setListening(bool on) async {
    emit(TransfersState(items: state.items, listening: on));
    await _native.transferListen(on);
  }

  @override
  Future<void> close() {
    _sub.cancel();
    return super.close();
  }
}

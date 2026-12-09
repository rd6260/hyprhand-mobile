import 'dart:io';
import 'dart:typed_data';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import '../data/hypr_client.dart';
import '../data/models.dart';
import '../data/native.dart';
import 'notice_cubit.dart';

class FilesState extends Equatable {
  const FilesState({
    this.cameras = const [],
    this.grabbing = false,
    this.shot,
    this.shotName = '',
    this.clip,
    this.clipBusy = false,
  });
  final List<RigCamera> cameras;
  final bool grabbing, clipBusy;
  final Uint8List? shot;
  final String shotName;
  final String? clip;

  FilesState copyWith({
    List<RigCamera>? cameras,
    bool? grabbing,
    Uint8List? shot,
    String? shotName,
    String? clip,
    bool? clipBusy,
  }) => FilesState(
    cameras: cameras ?? this.cameras,
    grabbing: grabbing ?? this.grabbing,
    shot: shot ?? this.shot,
    shotName: shotName ?? this.shotName,
    clip: clip ?? this.clip,
    clipBusy: clipBusy ?? this.clipBusy,
  );
  @override
  List<Object?> get props => [
    cameras,
    grabbing,
    identityHashCode(shot),
    shotName,
    clip,
    clipBusy,
  ];
}

class FilesCubit extends Cubit<FilesState> {
  FilesCubit(this._c, this._native, this._n) : super(const FilesState());
  final HyprClient _c;
  final Native _native;
  final NoticeCubit _n;

  Future<void> loadCameras() async {
    try {
      final j = await _c.getJson('/cameras') as List;
      if (isClosed) return;
      emit(
        state.copyWith(
          cameras: [for (final e in j) RigCamera.fromJson((e as Map).cast())],
        ),
      );
    } on ApiException {
      // monitors alone still work
    }
  }

  /// [source] is a monitor name or `cam:<node>`.
  Future<void> grab(String source) async {
    if (state.grabbing) return;
    emit(state.copyWith(grabbing: true));
    try {
      final cam = source.startsWith('cam:');
      final name = cam ? source.substring(4) : source;
      final png = await _c.getBytes(
        '/screenshot',
        query: {cam ? 'camera' : 'monitor': name},
      );
      if (isClosed) return;
      final t = DateTime.now()
          .toIso8601String()
          .split('.')
          .first
          .replaceAll(':', '-');
      emit(
        state.copyWith(grabbing: false, shot: png, shotName: '$name-$t.png'),
      );
    } on ApiException catch (e) {
      _n.error(e.status == 404 ? "The rig couldn't capture $source" : e);
      if (!isClosed) emit(state.copyWith(grabbing: false));
    }
  }

  Future<void> saveShot() async {
    final s = state.shot;
    if (s == null) return;
    await _native.saveImage(s, state.shotName)
        ? _n.info('Saved to Pictures/hyprhand')
        : _n.error("Couldn't save the image");
  }

  Future<void> receiveClip() async {
    if (state.clipBusy) return;
    emit(state.copyWith(clipBusy: true));
    try {
      final r = HyprClient.okOrThrow(await _c.getJson('/clipboard'));
      if (!isClosed) emit(state.copyWith(clip: '${r['text'] ?? ''}'));
    } on ApiException catch (e) {
      _n.error(e);
    } finally {
      if (!isClosed) emit(state.copyWith(clipBusy: false));
    }
  }

  Future<bool> sendClip(String text) async {
    try {
      await _c.call('/clipboard', {'text': text});
      _n.info('On the rig clipboard');
      return true;
    } on ApiException catch (e) {
      _n.error(e);
      return false;
    }
  }

  Future<void> openOnRig(String text) async {
    try {
      _n.info(await _c.shareText(text));
    } on ApiException catch (e) {
      _n.error(e);
    }
  }

  /// Saves one image and puts it on the rig clipboard.
  Future<void> shareImage(PickedFile f) async {
    try {
      final r = await _c.upload(
        File(f.path),
        f.name,
        path: '/share/api',
        field: 'files',
      );
      _n.info('${r['detail']} · on clipboard');
    } on ApiException catch (e) {
      _n.error(e);
    }
  }
}

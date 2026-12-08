import 'dart:convert';

import 'package:bloc/bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/pad_prefs.dart';

/// Gamepad layouts, stick feel, rumble and volume-button macros, kept on
/// the phone.
class PadCubit extends Cubit<PadPrefs> {
  PadCubit(this._p) : super(_load(_p));
  final SharedPreferences _p;

  static PadPrefs _load(SharedPreferences p) {
    try {
      return PadPrefs.fromJson(jsonDecode(p.getString('pad') ?? '{}'));
    } catch (_) {
      return const PadPrefs();
    }
  }

  void _set(PadPrefs s) {
    emit(s);
    _p.setString('pad', jsonEncode(s.toJson()));
  }

  void setFeel(StickFeel f) => _set(state.copyWith(feel: f));
  void setRumble(double v) => _set(state.copyWith(rumble: v));
  void setMacro(int dir, PadMacro m) => _set(
    dir > 0 ? state.copyWith(volumeUp: m) : state.copyWith(volumeDown: m),
  );

  void select(String name) {
    if (state.layouts.containsKey(name)) _set(state.copyWith(current: name));
  }

  /// Saves [l] as the current layout.
  void saveLayout(PadLayout l) =>
      _set(state.copyWith(layouts: {...state.layouts, state.current: l}));

  /// Copies the current layout under [name] and switches to it.
  void saveAs(String name) => _set(
    state.copyWith(
      layouts: {...state.layouts, name: state.layout},
      current: name,
    ),
  );

  void rename(String from, String to) {
    if (from == PadPrefs.standardName || state.layouts.containsKey(to)) return;
    final l = state.layouts[from];
    if (l == null) return;
    _set(
      state.copyWith(
        layouts: {
          for (final e in state.layouts.entries)
            e.key == from ? to : e.key: e.value,
        },
        current: state.current == from ? to : state.current,
      ),
    );
  }

  /// The standard layout can't go; it can only be reset.
  void delete(String name) {
    if (name == PadPrefs.standardName) return;
    _set(
      state.copyWith(
        layouts: {...state.layouts}..remove(name),
        current: state.current == name ? PadPrefs.standardName : state.current,
      ),
    );
  }
}

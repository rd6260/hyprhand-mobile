import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprhand_mobile/blocs/bindings_cubit.dart';
import 'package:hyprhand_mobile/blocs/commands_cubit.dart';
import 'package:hyprhand_mobile/blocs/deck_bloc.dart';
import 'package:hyprhand_mobile/blocs/files_cubit.dart';
import 'package:hyprhand_mobile/blocs/fleet_cubit.dart';
import 'package:hyprhand_mobile/blocs/macro_bloc.dart';
import 'package:hyprhand_mobile/blocs/nav_cubit.dart';
import 'package:hyprhand_mobile/blocs/notice_cubit.dart';
import 'package:hyprhand_mobile/blocs/pad_cubit.dart';
import 'package:hyprhand_mobile/blocs/transfers_cubit.dart';
import 'package:hyprhand_mobile/blocs/session_bloc.dart';
import 'package:hyprhand_mobile/blocs/settings_cubit.dart';
import 'package:hyprhand_mobile/blocs/theme_cubit.dart';
import 'package:hyprhand_mobile/data/bindings.dart';
import 'package:hyprhand_mobile/data/deck_repository.dart';
import 'package:hyprhand_mobile/data/deck_socket.dart';
import 'package:hyprhand_mobile/data/host_store.dart';
import 'package:hyprhand_mobile/data/hypr_client.dart';
import 'package:hyprhand_mobile/data/input_message.dart';
import 'package:hyprhand_mobile/data/models.dart';
import 'package:hyprhand_mobile/data/native.dart';
import 'package:hyprhand_mobile/data/pad.dart';
import 'package:hyprhand_mobile/data/pad_prefs.dart';
import 'package:hyprhand_mobile/ui/palette.dart';
import 'package:hyprhand_mobile/ui/screens/connect_screen.dart';
import 'package:hyprhand_mobile/ui/shell.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Set SHOTS to a directory to also write PNGs.
final shots = Platform.environment['SHOTS'];

class FakeClient extends HyprClient {
  FakeClient() : super(Uri.parse('http://rig:8765'));
  final calls = <(String, Object?)>[];
  @override
  Future<Object?> getJson(
    String path, {
    Duration timeout = Duration.zero,
  }) async => switch (path) {
    '/commands' => [
      for (final (i, l) in [
        'Reload Hyprland',
        'Update system',
        'Night light',
        'Open a terminal with a long name',
      ].indexed)
        {'id': i, 'label': l, 'cmd': 'hyprctl reload && notify-send done'},
    ],
    '/modes' => [
      {'id': 'Focus', 'label': 'Focus'},
      {'id': 'Movie', 'label': 'Movie'},
    ],
    '/api/config' => {
      'commands': [
        {'label': 'x', 'cmd': 'y'},
      ],
    },
    '/theme' => {
      'profile': 'green',
      'ambient': {'idle_min': 2.0, 'liturgy': true},
    },
    '/cameras' => [
      {'node': 'video0', 'name': 'USB2.0 HD UVC WebCam'},
    ],
    '/fleet' => [
      {
        'name': 'eva',
        'label': 'Eva',
        'url': 'https://eva.x.ts.net',
        'online': true,
      },
    ],
    _ => {'ok': true},
  };
  @override
  Future<Json> call(
    String path, [
    Object? body,
    String method = 'POST',
    Duration timeout = Duration.zero,
  ]) async {
    calls.add((path, body));
    return {'ok': true};
  }

  @override
  Future<Uint8List> getBytes(
    String path, {
    Map<String, String>? query,
    Duration timeout = Duration.zero,
  }) async => path == '/screenshot' && shot != null
      ? shot!
      : throw const ApiException('no frame', 404);
  static Uint8List? shot;
  @override
  Future<String> themeCss() async => '';
}

class FakeRepo extends DeckRepository {
  FakeRepo(FakeClient c)
    : super(const RigHost(url: 'http://rig:8765', label: 'evangelion'), c);
  final sent = <InputMessage>[];
  @override
  void start() {}
  @override
  void retryNow() {}
  @override
  bool send(InputMessage m) {
    sent.add(m);
    return true;
  }

  final pad = <Map<String, Object?>>[];
  bool padIsOpen = false;

  /// What the rig sends down /ws/pad (rumble).
  final padIn = StreamController<String>.broadcast();
  @override
  Stream<String> get padMessages => padIn.stream;
  @override
  void padOpen() => padIsOpen = true;
  @override
  void padClose() => padIsOpen = false;
  @override
  bool sendPad(String frame) {
    pad.add((jsonDecode(frame) as Map).cast());
    return true;
  }
}

final frame = DeckFrame.fromJson({
  'hypr': {
    'monitors': [
      {
        'name': 'eDP-1',
        'model': 'm',
        'w': 1920,
        'h': 1080,
        'refresh': 144,
        'active_ws': 3,
        'focused': true,
        'dpms': true,
      },
      {
        'name': 'HDMI-A-1',
        'model': 'm',
        'w': 2560,
        'h': 1440,
        'refresh': 60,
        'active_ws': 6,
        'focused': false,
        'dpms': true,
      },
    ],
    'windows': [
      {
        'address': '0x1',
        'title': 'nvim main.rs',
        'cls': 'kitty',
        'ws': 3,
        'monitor': 'eDP-1',
        'focused': true,
      },
      {
        'address': '0x2',
        'title': 'A browser tab with a really quite long page title',
        'cls': 'zen',
        'ws': 1,
        'monitor': 'eDP-1',
      },
      {
        'address': '0x3',
        'title': 'scratch',
        'cls': 'kitty',
        'ws': -98,
        'monitor': 'eDP-1',
      },
      {
        'address': '0x4',
        'title': 'Films',
        'cls': 'mpv',
        'ws': 6,
        'monitor': 'HDMI-A-1',
      },
    ],
    'active_window': {'class': 'kitty'},
  },
  'audio': {
    'volume': 69,
    'sinks': [
      {'id': 1, 'name': 'SYN-H200', 'active': true, 'volume': 69},
      {
        'id': 2,
        'name': 'Ryzen HD Audio Controller Analog Stereo',
        'active': false,
        'volume': 115,
      },
    ],
    'sources': [
      {
        'id': 3,
        'name': 'Ryzen HD Audio Controller Analog Stereo',
        'active': true,
        'volume': 40,
        'muted': true,
      },
    ],
    'recording': ['discord'],
    'players': [
      {
        'name': 'mpd',
        'status': 'Playing',
        'title': 'Band - Song',
        'art_key': '',
      },
      {
        'name': 'spotify',
        'status': 'Paused',
        'title': 'Some Artist - A Rather Long Track Title To Wrap',
        'art_key': '',
      },
    ],
    'now_playing': {
      'status': 'Paused',
      'title': 'Some Artist - A Rather Long Track Title To Wrap',
      'player': 'spotify',
      'art_key': '',
      'position_us': 63000000,
      'duration_us': 211000000,
    },
  },
  'telemetry': {
    'cpu': {'util': 37.2, 'temp': 63.0, 'mem_used': 11.2, 'mem_total': 15.0},
    'gpu': {
      'util': 12.0,
      'temp': 58.0,
      'vram_used': 1900.0,
      'vram_total': 4096.0,
    },
  },
  'sysinfo': {
    'tailscale': {
      'up': true,
      'self_name': 'evangelion',
      'online': 1,
      'total': 2,
    },
    'procs': [
      for (var i = 0; i < 8; i++)
        {
          'pid': i + 9,
          'name': 'process-number-$i',
          'mem': 126907600000.0,
          'mine': false,
        },
    ],
    'boot': 1700000000,
  },
});

class Rig {
  late FakeRepo repo;
  late DeckBloc deck;
  late NavCubit nav;
  late BindingsCubit bindings;
  late PadCubit pad;
  late MacroBloc macros;
  late NoticeCubit notices;
  final boundary = GlobalKey();

  /// Calls the app made into MainActivity.
  final native = <MethodCall>[];
}

/// A call from MainActivity into the app, e.g. a volume key.
Future<void> fromNative(WidgetTester t, String method, [Object? args]) =>
    t.binding.defaultBinaryMessenger.handlePlatformMessage(
      'hyprhand/native',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      (_) {},
    );

Future<Rig> mount(
  WidgetTester t,
  Size size, {
  Widget? screen,
  double textScale = 1,
}) async {
  final rig = Rig();
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('hyprhand/native'),
    (c) async {
      rig.native.add(c);
      return null;
    },
  );
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final client = FakeClient();
  rig.repo = FakeRepo(client);
  final notices = NoticeCubit();
  rig.deck = DeckBloc(rig.repo, notices);
  rig.nav = NavCubit();
  rig.notices = notices;
  rig.bindings = BindingsCubit(prefs);
  rig.pad = PadCubit(prefs);
  rig.macros = MacroBloc(rig.deck, rig.bindings, notices);
  await t.pumpWidget(
    RepaintBoundary(
      key: rig.boundary,
      child: RepositoryProvider(
        create: (_) => Native(),
        child: MultiBlocProvider(
          providers: [
            BlocProvider(create: (_) => SettingsCubit(prefs)),
            BlocProvider(create: (_) => ThemeCubit(prefs)),
            BlocProvider.value(value: notices),
            BlocProvider(create: (_) => rig.bindings),
            BlocProvider(create: (_) => rig.pad),
            BlocProvider(create: (c) => TransfersCubit(c.read<Native>())),
            BlocProvider(create: (_) => SessionBloc(HostStore(prefs))),
          ],
          child: PaletteScope(
            palette: Palette.green,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildTheme(Palette.green),
              builder: (c, child) => MediaQuery.withClampedTextScaling(
                minScaleFactor: textScale,
                maxScaleFactor: textScale,
                child: child!,
              ),
              home:
                  screen ??
                  MultiBlocProvider(
                    providers: [
                      BlocProvider(create: (_) => rig.deck),
                      BlocProvider(create: (_) => rig.nav),
                      BlocProvider(create: (_) => rig.macros),
                      BlocProvider(create: (_) => FleetCubit(client)),
                      BlocProvider(
                        create: (_) => CommandsCubit(client, notices),
                      ),
                      BlocProvider(
                        create: (c) =>
                            FilesCubit(client, c.read<Native>(), notices),
                      ),
                    ],
                    child: const Shell(),
                  ),
            ),
          ),
        ),
      ),
    ),
  );
  // ignore: invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member
  rig.deck.emit(
    DeckState(
      frame: frame,
      link: Link.online,
      hasFrame: true,
      brightness: const {'eDP-1': 28},
      context: ContextConfig.fromJson(const {
        'apps': {
          'kitty': {
            'label': 'Kitty',
            'show': 'focus',
            'controls': [
              {'label': 'New tab', 'key': 't', 'mods': 'CTRL'},
            ],
          },
        },
      }),
    ),
  );
  await t.pump(const Duration(milliseconds: 100));
  return rig;
}

Future<void> shoot(WidgetTester t, Rig rig, String name) async {
  expect(t.takeException(), isNull, reason: name);
  if (shots == null) return;
  await t.runAsync(() async {
    final b =
        rig.boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final img = await b.toImage();
    final d = await img.toByteData(format: ui.ImageByteFormat.png);
    await File('$shots/$name.png').writeAsBytes(d!.buffer.asUint8List());
    img.dispose();
  });
}

Future<void> unmount(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 5));
}

void main() {
  setUpAll(() async {
    Future<void> font(String fam, List<String> files) async {
      final l = FontLoader(fam);
      for (final f in files) {
        l.addFont(File(f).readAsBytes().then((b) => ByteData.sublistView(b)));
      }
      await l.load();
    }

    await font(mono, [
      for (final w in ['Regular', 'Medium', 'SemiBold'])
        'assets/fonts/IBMPlexMono-$w.ttf',
    ]);
    await font(display, [
      for (final w in ['Medium', 'SemiBold', 'Bold'])
        'assets/fonts/ChakraPetch-$w.ttf',
    ]);
    final root = Platform.environment['FLUTTER_ROOT'];
    final icons = File(
      '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (icons.existsSync()) await font('MaterialIcons', [icons.path]);
  });

  const sizes = {
    'phone': (Size(412, 915), 1.0),
    'small': (Size(320, 600), 1.0),
    'land': (Size(915, 412), 1.0),
    'bigtext': (Size(412, 915), 1.5),
  };
  for (final e in sizes.entries) {
    for (final page in DeckPage.values) {
      testWidgets('${page.name} @ ${e.key}', (t) async {
        final rig = await mount(t, e.value.$1, textScale: e.value.$2);
        rig.nav.go(page);
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        await shoot(t, rig, '${page.name}-${e.key}');
        if (page == DeckPage.remote) {
          rig.bindings.add(
            PhoneButton.volumeUp,
            const ActionStep(StepKind.keys, ['ctrl', 'shift', 't']),
          );
          rig.bindings.add(
            PhoneButton.volumeUp,
            const ActionStep(StepKind.command, [
              'A command with a long name',
              'x',
            ]),
          );
          for (final tab in ['Keys', 'Type', 'Buttons']) {
            await t.tap(find.text(tab));
            await t.pump(const Duration(milliseconds: 300));
            await shoot(t, rig, 'remote-$tab-${e.key}');
          }
        }
        await unmount(t);
      });
    }
    testWidgets('connect @ ${e.key}', (t) async {
      const h = RigHost(url: 'http://192.168.1.20:8765', label: 'evangelion');
      final a = await mount(
        t,
        e.value.$1,
        textScale: e.value.$2,
        screen: const Scaffold(body: PickerScreen([h])),
      );
      await shoot(t, a, 'picker-${e.key}');
      await unmount(t);
      final b = await mount(
        t,
        e.value.$1,
        textScale: e.value.$2,
        screen: const Scaffold(
          body: LoginScreen(SessionLogin(h, error: 'invalid PIN')),
        ),
      );
      await t.pump(const Duration(milliseconds: 400));
      await shoot(t, b, 'login-${e.key}');
      await unmount(t);
    });
  }

  testWidgets('grabbed shot opens full screen', (t) async {
    FakeClient.shot = await t.runAsync(() async {
      final r = ui.PictureRecorder();
      final c = ui.Canvas(r);
      c.drawRect(
        const ui.Rect.fromLTWH(0, 0, 1920, 1080),
        ui.Paint()..color = const ui.Color(0xff203040),
      );
      c.drawCircle(
        const ui.Offset(960, 540),
        400,
        ui.Paint()..color = const ui.Color(0xffffaa00),
      );
      final img = await r.endRecording().toImage(1920, 1080);
      final d = await img.toByteData(format: ui.ImageByteFormat.png);
      return d!.buffer.asUint8List();
    });
    for (final size in [const Size(400, 860)]) {
      final rig = await mount(t, size);
      rig.nav.go(DeckPage.files);
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('Grab'));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await t.pump(const Duration(milliseconds: 300));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await t.pump();
      await t.ensureVisible(find.byType(Image).first);
      await t.tap(find.byType(Image).first);
      await t.pump(const Duration(seconds: 1));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await t.pump(const Duration(seconds: 1));
      await shoot(t, rig, 'viewer-${size.width.round()}');
      await t.tap(find.bySemanticsLabel('Close'));
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      expect(find.bySemanticsLabel('Close'), findsNothing);
      await unmount(t);
    }
    FakeClient.shot = null;
  });

  testWidgets('drag a window onto a workspace moves it; tap focuses', (
    t,
  ) async {
    final rig = await mount(t, const Size(412, 915));
    final calls = (rig.repo.client as FakeClient).calls;
    await t.tap(find.text('nvim main.rs'));
    await t.pump();
    expect(calls.last.$1, '/hypr/focus');
    final g = await t.startGesture(t.getCenter(find.text('nvim main.rs')));
    await t.pump(const Duration(milliseconds: 450));
    final target = find.widgetWithText(GestureDetector, '5').first;
    await g.moveTo(t.getCenter(target));
    await t.pump();
    await g.up();
    await t.pump();
    expect(calls.last.$1, '/hypr/move');
    expect(calls.last.$2, {'address': '0x1', 'workspace': 5});
    await unmount(t);
  });

  testWidgets('audio: swipe the art to switch players; rows are sliders', (
    t,
  ) async {
    final rig = await mount(t, const Size(412, 915));
    final calls = (rig.repo.client as FakeClient).calls;
    rig.nav.go(DeckPage.audio);
    await t.pump(const Duration(milliseconds: 300));

    // Opens on the rig's current player (spotify, second of two).
    expect(find.text('spotify · paused'), findsOneWidget);
    await t.fling(find.byType(PageView), const Offset(300, 0), 1000);
    await t.pumpAndSettle();
    expect(calls.last.$1, '/media/player');
    expect(calls.last.$2, {'name': 'mpd'});
    // Shown straight away, before the rig reports back.
    expect(find.text('Band - Song'), findsOneWidget);
    expect(find.text('mpd · playing'), findsOneWidget);

    // Non-default output: its own volume, relative to where it was.
    final ryzen = find.text('Ryzen HD Audio Controller Analog Stereo').first;
    await t.drag(ryzen, const Offset(-100, 0));
    await t.pump();
    final last = calls.lastWhere((c) => c.$1 == '/audio/device/volume');
    expect((last.$2 as Map)['id'], 2);
    expect((last.$2 as Map)['pct'], lessThan(115));
    expect((last.$2 as Map)['pct'], greaterThan(70));

    // Default output: the same volume as the deck's slider.
    await t.drag(find.text('SYN-H200'), const Offset(-40, 0));
    await t.pump();
    expect(calls.last.$1, '/audio/volume');
    expect(rig.deck.state.volume, lessThan(69));

    await t.tap(ryzen);
    await t.pump();
    expect(calls.last.$1, '/audio/sink');
    expect(calls.last.$2, {'id': 2});

    await t.tap(find.byTooltip('Unmute'));
    await t.pump();
    expect(calls.last.$1, '/audio/device/mute');
    expect(calls.last.$2, {'id': 3});
    expect(rig.deck.state.audio.micMuted, isFalse);
    await unmount(t);
  });

  testWidgets('gamepad: buttons, sticks and d-pad send whole-pad frames', (
    t,
  ) async {
    final rig = await mount(t, const Size(915, 412));
    final pad = rig.repo.pad;
    rig.nav.go(DeckPage.gamepad);
    await t.pump(const Duration(milliseconds: 50));
    expect(rig.repo.padIsOpen, isTrue);

    // A and the left trigger held together, by two fingers.
    final a = await t.startGesture(t.getCenter(find.text('A')));
    final lt = await t.startGesture(t.getCenter(find.text('LT')), pointer: 7);
    await t.pump();
    expect(pad.last['b'], PadBit.a);
    expect(pad.last['lt'], 255);

    // Push the left stick right while A stays down.
    final stick = find.bySemanticsLabel('Left stick');
    final s = await t.startGesture(t.getCenter(stick), pointer: 8);
    await s.moveBy(const Offset(200, 0));
    await t.pump(const Duration(milliseconds: 20));
    expect(pad.last['lx'], 32767);
    expect(pad.last['ly'], 0);
    expect(pad.last['b'], PadBit.a);

    await a.up();
    await lt.up();
    await s.up();
    await t.pump(const Duration(milliseconds: 20));
    expect(pad.last, {
      'b': 0, 'lx': 0, 'ly': 0, 'rx': 0, 'ry': 0, 'lt': 0, 'rt': 0, //
    });

    // A thumb on the d-pad's corner is a diagonal.
    final dpad = t.getRect(find.bySemanticsLabel('D-pad'));
    final d = await t.startGesture(dpad.topRight + const Offset(-6, 6));
    await t.pump();
    expect(pad.last['b'], PadBit.up | PadBit.right);
    await d.up();
    await t.pump();

    // Closing lets go of everything and drops the socket.
    await t.tap(find.byTooltip('Close gamepad'));
    await t.pump();
    expect(rig.nav.state, DeckPage.more);
    expect(rig.repo.padIsOpen, isFalse);
    expect(pad.last['b'], 0);
    await unmount(t);
  });

  testWidgets('gamepad: rumble reaches the motor; volume buttons play macros', (
    t,
  ) async {
    final rig = await mount(t, const Size(915, 412));
    final pad = rig.repo.pad;
    rig.pad.setMacro(
      1,
      const PadMacro(mode: MacroMode.hold, holdBits: PadBit.a | PadBit.rt),
    );
    rig.pad.setMacro(
      -1,
      const PadMacro(
        mode: MacroMode.sequence,
        steps: [
          MacroStep(PadBit.b, 50),
          MacroStep(0, 50),
          MacroStep(PadBit.x, 50),
        ],
      ),
    );
    rig.nav.go(DeckPage.gamepad);
    await t.pump(const Duration(milliseconds: 50));

    // Both volume keys are taken over while the pad is open.
    final capture = rig.native.lastWhere((c) => c.method == 'captureKeys');
    expect(capture.arguments, containsPair('up', true));
    expect(capture.arguments, containsPair('down', true));

    MethodCall rumble() => rig.native.lastWhere((c) => c.method == 'rumble');
    rig.repo.padIn.add('{"rumble":{"strong":65535,"weak":0,"ms":200}}');
    await t.pump();
    expect(rumble().arguments, {'amp': 255, 'ms': 200});
    rig.repo.padIn.add('{"rumble":{"strong":0,"weak":0,"ms":0}}');
    await t.pump();
    expect(rumble().arguments, {'amp': 0, 'ms': 0});
    // Half strength in settings halves it.
    rig.pad.setRumble(.5);
    rig.repo.padIn.add('{"rumble":{"strong":65535,"weak":0,"ms":0}}');
    await t.pump();
    expect(rumble().arguments, {'amp': 128, 'ms': 10000});

    // Hold: volume up is A + RT for as long as it is held.
    final calls = (rig.repo.client as FakeClient).calls.length;
    await fromNative(t, 'volumeKey', {'dir': 1, 'held': false});
    await fromNative(t, 'volumeKey', {'dir': 1, 'held': true});
    await t.pump();
    expect(pad.last['b'], PadBit.a);
    expect(pad.last['rt'], 255);
    await fromNative(t, 'volumeKeyUp', 1);
    await t.pump();
    expect(pad.last['b'], 0);
    expect(pad.last['rt'], 0);
    // …and the rig's volume was left alone.
    expect((rig.repo.client as FakeClient).calls.length, calls);

    // Macro: volume down plays B, a pause, then X, once per press.
    final from = pad.length;
    await fromNative(t, 'volumeKey', {'dir': -1, 'held': false});
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 30));
    }
    final bs = [for (final f in pad.skip(from)) f['b']];
    expect(bs, containsAllInOrder([PadBit.b, 0, PadBit.x, 0]));
    expect(bs.where((b) => b == PadBit.b), hasLength(1));
    await unmount(t);
  });

  testWidgets('gamepad: edit a layout, hide a control, save it as another', (
    t,
  ) async {
    final rig = await mount(t, const Size(915, 412));
    rig.nav.go(DeckPage.gamepad);
    await t.pump(const Duration(milliseconds: 50));

    await t.tap(find.byTooltip('Gamepad settings'));
    await t.pumpAndSettle();
    await shoot(t, rig, 'gamepad-settings');
    await t.tap(find.text('Edit'));
    await t.pumpAndSettle();

    final stick = find.bySemanticsLabel('Edit Left stick');
    await t.drag(stick, const Offset(80, 30));
    await t.pump();
    await t.tap(find.text('Hide'));
    await t.pump();
    await shoot(t, rig, 'gamepad-edit');
    await t.tap(find.text('Done'));
    await t.pump();

    var l = rig.pad.state.layout;
    const std = PadLayout.standard;
    expect(l.hidden, {PadControl.leftStick});
    expect(
      l.of(PadControl.leftStick).cx,
      greaterThan(std.of(PadControl.leftStick).cx),
    );
    // Hidden controls are gone while playing.
    expect(find.bySemanticsLabel('Left stick'), findsNothing);
    expect(find.bySemanticsLabel('Right stick'), findsOneWidget);

    // Save it under a new name; switching back brings the other one back.
    await t.tap(find.byTooltip('Gamepad settings'));
    await t.pumpAndSettle();
    await t.tap(find.text('Save as…'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'No stick');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(rig.pad.state.current, 'No stick');
    await t.tap(find.text('Standard'));
    await t.pumpAndSettle();
    l = rig.pad.state.layout;
    expect(rig.pad.state.current, 'Standard');
    expect(rig.pad.state.layouts['No stick']!.hidden, {PadControl.leftStick});

    // Reset in the editor goes back to the stock layout.
    await t.tap(find.text('Edit'));
    await t.pumpAndSettle();
    await t.tap(find.text('Reset'));
    await t.tap(find.text('Done'));
    await t.pump();
    expect(rig.pad.state.layout, std);
    expect(find.bySemanticsLabel('Left stick'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('transfers: progress, pause, resume, and the rig\'s outbox', (
    t,
  ) async {
    final rig = await mount(t, const Size(400, 860));
    rig.nav.go(DeckPage.files);
    await t.pump(const Duration(milliseconds: 300));
    MethodCall last(String m) => rig.native.lastWhere((c) => c.method == m);

    await t.tap(find.text('Send files to the rig'));
    await t.pump();
    expect(last('transferPick').arguments, isNull);

    await fromNative(t, 'transfers', '''[
      {"id":"a1","up":true,"name":"holiday.mp4","size":104857600,
       "done":52428800,"state":"active","rate":5242880},
      {"id":"b2","up":false,"name":"notes.pdf","size":2048,"done":512,
       "state":"paused"},
      {"id":"c3","up":true,"name":"old.zip","size":10,"done":10,
       "state":"done","saved":"old-1.zip"},
      {"id":"d4","up":false,"name":"gone.iso","size":10,"done":0,
       "state":"failed","error":"No longer on the rig"}
    ]''');
    await t.pump();
    await t.scrollUntilVisible(
      find.text('gone.iso'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pump();
    await shoot(t, rig, 'transfers');
    expect(
      find.text('50.0 MB of 100.0 MB · 5.0 MB/s · 10s left'),
      findsOneWidget,
    );
    expect(find.text('Paused · 512 B of 2.0 KB'), findsOneWidget);
    expect(find.text('Sent · saved as old-1.zip'), findsOneWidget);
    expect(find.text('No longer on the rig'), findsOneWidget);

    await t.tap(find.byTooltip('Pause holiday.mp4'));
    expect(last('transferPause').arguments, 'a1');
    await t.tap(find.byTooltip('Resume notes.pdf'));
    expect(last('transferResume').arguments, 'b2');
    await t.tap(find.byTooltip('Cancel notes.pdf'));
    expect(last('transferCancel').arguments, 'b2');
    // Finished ones have nothing to pause or cancel.
    expect(find.byTooltip('Cancel old.zip'), findsNothing);
    await t.scrollUntilVisible(
      find.text('Clear finished'),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await t.tap(find.text('Clear finished'));
    expect(rig.native.where((c) => c.method == 'transferClear'), hasLength(1));

    await t.ensureVisible(find.byType(Switch));
    await t.tap(find.byType(Switch));
    await t.pump();
    expect(last('transferListen').arguments, isTrue);

    // `hyprhand send` shows up in the deck state: fetch it now, once.
    Future<void> outbox(List<String> ids) async {
      // ignore: invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member
      rig.deck.emit(
        rig.deck.state.copyWith(
          frame: DeckFrame.fromJson({
            'outbox': [
              for (final i in ids) {'id': i, 'name': '$i.bin', 'size': 1},
            ],
          }),
        ),
      );
      await t.pump();
    }

    // Opening the app checks once (and retries what stalled)…
    int polls() => rig.native.where((c) => c.method == 'transferPoll').length;
    expect(polls(), 1);
    // …then each new send from the rig checks again.
    await outbox(['x']);
    expect(polls(), 2);
    await outbox(['x']);
    expect(polls(), 2);
    await outbox(['x', 'y']);
    expect(polls(), 3);
    await outbox([]);
    expect(polls(), 3);
    await unmount(t);
  });

  testWidgets('back walks up, killing a process needs confirmation', (t) async {
    final rig = await mount(t, const Size(412, 915));
    final calls = (rig.repo.client as FakeClient).calls;
    rig.nav.go(DeckPage.system);
    await t.pump();
    await t.ensureVisible(find.byTooltip('End process-number-0'));
    await t.pump();
    await t.tap(find.byTooltip('End process-number-0'));
    await t.pump(const Duration(milliseconds: 400));
    expect(calls.where((c) => c.$1 == '/sys/kill'), isEmpty);
    await t.tap(find.text('End process'));
    await t.pump(const Duration(milliseconds: 400));
    expect(calls.where((c) => c.$1 == '/sys/kill').length, 1);
    await t.binding.handlePopRoute();
    await t.pump(const Duration(milliseconds: 400));
    expect(rig.nav.state, DeckPage.more);
    await t.binding.handlePopRoute();
    await t.pump(const Duration(milliseconds: 400));
    expect(rig.nav.state, DeckPage.deck);
    await unmount(t);
  });

  // ── hardware buttons ──

  Future<void> key(WidgetTester t, String method, [Object? args]) async {
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
      'hyprhand/native',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      (_) {},
    );
    await t.pump();
    await t.pump();
  }

  Future<void> vol(WidgetTester t, int dir, {bool held = false}) =>
      key(t, 'volumeKey', {'dir': dir, 'held': held});

  testWidgets('assign through the editor, then press', (t) async {
    final rig = await mount(t, const Size(412, 915));
    rig.nav.go(DeckPage.remote);
    await t.pump();
    await t.tap(find.text('Buttons'));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('Assign').first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.text('ctrl'));
    await t.pump();
    await t.tap(find.text('tab'));
    await t.pump();
    await shoot(t, rig, 'step-editor');
    await t.tap(find.text('Save: Ctrl + Tab'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(rig.bindings.state.of(PhoneButton.volumeUp).steps, [
      const ActionStep(StepKind.keys, ['ctrl', 'tab']),
    ]);

    await vol(t, 1); // still off: plain rig volume
    expect(rig.repo.sent, isEmpty);
    expect((rig.repo.client as FakeClient).calls.last.$1, '/audio/volume');
    await t.tap(find.text('Buttons are OFF'));
    await t.pump();
    await vol(t, 1);
    expect(rig.repo.sent, [
      InputMessage.combo(const ['ctrl', 'tab']),
    ]);
    await vol(t, 1, held: true); // repeat is off
    expect(rig.repo.sent.length, 1);
    rig.bindings.setRepeat(PhoneButton.volumeUp, true);
    await vol(t, 1, held: true);
    expect(rig.repo.sent.length, 2);
    await unmount(t);
  });

  testWidgets('chain runs in order; turning off stops it midway', (t) async {
    final rig = await mount(t, const Size(412, 915));
    const b = PhoneButton.power;
    rig.bindings
      ..add(b, const ActionStep(StepKind.click, ['left']))
      ..add(b, const ActionStep(StepKind.wait, ['500']))
      ..add(b, const ActionStep(StepKind.text, ['hi']));
    await key(t, 'powerKey');
    expect(rig.repo.sent, isEmpty);
    rig.bindings.setEnabled(true);
    await key(t, 'powerKey');
    expect(rig.repo.sent, [InputMessage.click('left')]);
    await t.pump(const Duration(milliseconds: 600));
    expect(rig.repo.sent.last, InputMessage.text('hi'));
    rig.repo.sent.clear();
    await key(t, 'powerKey');
    rig.bindings.setEnabled(false);
    await t.pump(const Duration(milliseconds: 600));
    expect(rig.repo.sent, [InputMessage.click('left')]);
    await unmount(t);
  });

  testWidgets('commands match by content; missing ones abort the chain', (
    t,
  ) async {
    final rig = await mount(t, const Size(412, 915));
    const b = PhoneButton.volumeDown;
    rig.bindings
      ..setEnabled(true)
      ..add(
        b,
        const ActionStep(StepKind.command, [
          'Night light',
          'hyprctl reload && notify-send done',
        ]),
      )
      ..add(b, const ActionStep(StepKind.command, ['Gone', 'rm']))
      ..add(b, const ActionStep(StepKind.click, ['left']));
    await vol(t, -1);
    await t.pump(const Duration(milliseconds: 100));
    final calls = (rig.repo.client as FakeClient).calls;
    expect(calls.where((c) => c.$1 == '/commands/run').map((c) => c.$2), [
      {'id': 2},
    ]);
    expect(rig.notices.state!.text, contains('Gone'));
    expect(rig.repo.sent, isEmpty);
    await unmount(t);
  });

  test('bindings persist and survive junk', () async {
    SharedPreferences.setMockInitialValues({});
    final p = await SharedPreferences.getInstance();
    final a = BindingsCubit(p)
      ..setEnabled(true)
      ..add(PhoneButton.power, const ActionStep(StepKind.wait, ['5']))
      ..add(PhoneButton.power, const ActionStep(StepKind.text, ['x']))
      ..move(PhoneButton.power, 1, -1);
    expect(BindingsCubit(p).state, a.state);
    expect(a.state.of(PhoneButton.power).steps.first.kind, StepKind.text);
    await p.setString(
      'bindings',
      '{"on":true,"power":{"steps":[{"k":"nope","a":["1"]},3,{"k":"command","a":["x"]}]}}',
    );
    expect(BindingsCubit(p).state.armed(PhoneButton.power), isFalse);
  });
}

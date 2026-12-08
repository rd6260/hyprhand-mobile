import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'host_store.dart';
import 'hypr_client.dart';
import 'models.dart';

/// Every rig the phone can find: the Wi-Fi scan and the tailnet lookup
/// together, each rig once.
Stream<RigHost> scanAll(HostStore store) {
  final out = StreamController<RigHost>();
  final seen = <String>{};
  var open = 2;
  final subs = [
    for (final s in [scanLan(), scanTailnet(store)])
      s.listen(
        (h) {
          if (seen.add(h.url)) out.add(h);
        },
        onError: (_) {},
        onDone: () {
          if (--open == 0) out.close();
        },
      ),
  ];
  out.onCancel = () {
    for (final s in subs) {
      s.cancel();
    }
  };
  return out.stream;
}

/// Looks for hyprhand servers on the phone's own /24 networks, port 8765.
Stream<RigHost> scanLan() async* {
  final nets = <String>{};
  for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
    for (final a in i.addresses) {
      final p = a.address.split('.');
      final o1 = int.parse(p[0]), o2 = int.parse(p[1]);
      final private =
          o1 == 10 ||
          (o1 == 172 && o2 >= 16 && o2 < 32) ||
          (o1 == 192 && o2 == 168);
      if (private) nets.add(p.take(3).join('.'));
    }
  }
  final targets = [
    for (final n in nets)
      for (var i = 1; i < 255; i++) '$n.$i',
  ];
  final out = StreamController<RigHost>();
  var next = 0;
  Future<void> worker() async {
    while (next < targets.length && !out.isClosed) {
      final ip = targets[next++];
      if (await _portOpen(ip, 8765)) {
        final url = 'http://$ip:8765';
        if (await isHyprhand(url)) out.add(RigHost(url: url, label: ip));
      }
    }
  }

  out.onCancel = () => next = targets.length;
  unawaited(
    Future.wait([for (var i = 0; i < 48; i++) worker()])
        .whenComplete(out.close),
  );
  yield* out.stream;
}

/// True when the phone has a Tailscale (100.64.0.0/10) address.
Future<bool> onTailnet() async {
  for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
    for (final a in i.addresses) {
      final b = a.rawAddress;
      if (b[0] == 100 && b[1] >= 64 && b[1] < 128) return true;
    }
  }
  return false;
}

/// Rigs on the tailnet. The phone can't list tailnet peers, and their
/// 100.64.0.0/10 addresses are far too many to probe, so every rig it holds
/// a session for is asked who else is there (`/discover`), and each
/// candidate is then checked from the phone itself: HTTPS first (tailscale
/// serve), then plain HTTP on the port.
Stream<RigHost> scanTailnet(HostStore store) async* {
  final candidates = <String, List<String>>{};
  await Future.wait([
    for (final h in store.hosts())
      () async {
        final token = await store.token(h);
        if (token == null) return;
        final c = HyprClient(h.uri, token: token);
        try {
          final list = await c.getJson(
            '/discover',
            timeout: const Duration(seconds: 8),
          );
          for (final e in list is List ? list : const []) {
            if (e is! Map) continue;
            final name = '${e['name'] ?? ''}';
            final urls = [for (final u in e['urls'] as List? ?? []) '$u'];
            if (name.isEmpty || urls.isEmpty) continue;
            (candidates[name] ??= []).addAll(
              urls.where((u) => !candidates[name]!.contains(u)),
            );
          }
        } catch (_) {
          // An older rig without /discover, or one that's offline.
        } finally {
          c.close();
        }
      }(),
  ]);
  final out = StreamController<RigHost>();
  unawaited(
    Future.wait([
      for (final MapEntry(key: name, value: urls) in candidates.entries)
        () async {
          for (final url in urls) {
            if (out.isClosed) return;
            if (await isHyprhand(url)) {
              out.add(RigHost(url: url, label: name));
              return;
            }
          }
        }(),
    ]).whenComplete(out.close),
  );
  yield* out.stream;
}

Future<bool> _portOpen(String ip, int port) async {
  try {
    final s = await Socket.connect(
      ip,
      port,
      timeout: const Duration(milliseconds: 600),
    );
    s.destroy();
    return true;
  } catch (_) {
    return false;
  }
}

/// Whether [base] serves hyprhand (its web manifest names it).
Future<bool> isHyprhand(String base) async {
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 3);
  try {
    return await () async {
      final r = await (await c.getUrl(
        Uri.parse(base).replace(path: '/static/manifest.webmanifest'),
      )).close();
      final j = jsonDecode(await utf8.decodeStream(r));
      return j is Map && j['name'] == 'hyprhand';
    }().timeout(const Duration(seconds: 4));
  } catch (_) {
    return false;
  } finally {
    c.close(force: true);
  }
}

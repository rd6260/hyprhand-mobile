import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyprhand_mobile/data/host_store.dart';
import 'package:hyprhand_mobile/data/lan_scan.dart';
import 'package:hyprhand_mobile/data/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('tailnet scan asks known rigs and keeps the URLs that answer', () async {
    final rig = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final base = 'http://127.0.0.1:${rig.port}';
    final cookies = <String?>[];
    rig.listen((r) {
      final res = r.response..headers.contentType = ContentType.json;
      switch (r.uri.path) {
        case '/discover':
          cookies.add(r.headers.value('cookie'));
          res.write(
            jsonEncode([
              // The first URL is dead: the next one must still be tried.
              {
                'name': 'momo',
                'urls': ['http://127.0.0.1:1', base],
              },
              {
                'name': 'gone',
                'urls': ['http://127.0.0.1:1'],
              },
            ]),
          );
        case '/static/manifest.webmanifest':
          res.write(jsonEncode({'name': 'hyprhand'}));
        default:
          res.statusCode = 404;
      }
      res.close();
    });
    addTearDown(() => rig.close(force: true));

    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final store = HostStore(await SharedPreferences.getInstance());
    final known = RigHost(url: base, label: 'eva');
    final loggedOut = const RigHost(url: 'http://127.0.0.1:2', label: 'x');
    await store.save(known);
    await store.save(loggedOut);
    await store.setToken(known, 'tok');

    final found = await scanTailnet(store).toList();
    expect(found, [RigHost(url: base, label: 'momo')]);
    // Only the rig with a session is asked, with that session.
    expect(cookies, ['hyprhand_session=tok']);
  });
}

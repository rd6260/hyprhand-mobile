import 'dart:convert';

import 'deck_socket.dart';
import 'hypr_client.dart';
import 'input_message.dart';
import 'models.dart';

/// Everything live for one logged-in rig.
class DeckRepository {
  DeckRepository(this.host, this.client)
    : _state = DeckSocket(client, '/ws'),
      _input = DeckSocket(client, '/ws/input'),
      _pad = DeckSocket(client, '/ws/pad');

  final RigHost host;
  final HyprClient client;
  final DeckSocket _state;
  final DeckSocket _input;

  /// Open only while the gamepad screen is: the rig's virtual controller
  /// lives exactly as long as this socket.
  final DeckSocket _pad;
  bool _padWanted = false;

  Stream<Link> get links => _state.links;

  Stream<DeckFrame> get frames => _state.messages.expand((m) {
    try {
      return [DeckFrame.fromJson((jsonDecode(m) as Map).cast())];
    } catch (_) {
      return const <DeckFrame>[]; // a malformed frame must not kill the feed
    }
  });

  void start() {
    _state.start();
    _input.start();
    if (_padWanted) _pad.start();
  }

  void pause() {
    _state.stop();
    _input.stop();
    _pad.stop();
  }

  void retryNow() {
    _state.retryNow();
    _input.retryNow();
    _pad.retryNow();
  }

  bool send(InputMessage m) => _input.send(jsonEncode(m.json));

  Stream<Link> get padLinks => _pad.links;

  /// Rumble from games, as JSON text (see [Rumble.parse]).
  Stream<String> get padMessages => _pad.messages;

  void padOpen() {
    _padWanted = true;
    _pad.start();
  }

  void padClose() {
    _padWanted = false;
    _pad.stop();
  }

  bool sendPad(String frame) => _pad.send(frame);

  void dispose() {
    _state.dispose();
    _input.dispose();
    _pad.dispose();
    client.close();
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:hyprhand_mobile/data/models.dart';
import 'package:hyprhand_mobile/data/transfers.dart';

void main() {
  test('transfers parse from the service, junk is dropped', () {
    final l = Transfer.parseList(
      '[{"id":"a","up":true,"name":"x","size":100,"done":25,'
      '"state":"active","rate":10},"junk",{"id":"b","state":"done"}]',
    );
    expect(l, hasLength(2));
    expect(l[0].progress, .25);
    expect(l[0].eta, 8);
    expect(l[0].canPause, isTrue);
    expect(l[1].finished, isTrue);
    expect(l[1].progress, 1);
    expect(Transfer.parseList('not json'), isEmpty);
    expect(Transfer.parseList(null), isEmpty);
  });

  test('sizes and times read naturally', () {
    expect(humanBytes(512), '512 B');
    expect(humanBytes(1536), '1.5 KB');
    expect(humanBytes(5 * 1024 * 1024 * 1024), '5.0 GB');
    expect(humanEta(42), '42s');
    expect(humanEta(125), '2m 5s');
    expect(humanEta(3720), '1h 2m');
  });

  test('the rig\'s outbox rides in the deck state', () {
    final f = DeckFrame.fromJson({
      'outbox': [
        {'id': 'abc', 'name': 'a.txt', 'size': 3},
        'junk',
      ],
    });
    expect(f.outbox, ['abc']);
    expect(DeckFrame.fromJson({}).outbox, isEmpty);
  });
}

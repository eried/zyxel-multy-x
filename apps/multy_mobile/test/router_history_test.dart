import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/router_history.dart';

void main() {
  group('RouterHistoryEntry', () {
    test('display name falls back to the JID-local part', () {
      final e = RouterHistoryEntry(jid: 'abc123@xmpp.zyxel.com/multyctl-xy');
      expect(e.displayName, 'abc123');
    });

    test('display name uses the label when set', () {
      final e = RouterHistoryEntry(
          jid: 'abc123@xmpp.zyxel.com', label: 'Beach house');
      expect(e.displayName, 'Beach house');
    });

    test('display name falls back to raw JID with no @', () {
      final e = RouterHistoryEntry(jid: 'plain-id');
      expect(e.displayName, 'plain-id');
    });

    test('toJson / fromJson round-trips jid, label, lastUsed', () {
      final then = DateTime.utc(2026, 11, 1, 12, 30);
      final e = RouterHistoryEntry(
          jid: 'jid@x.com/r', label: 'Home', lastUsed: then);
      final back = RouterHistoryEntry.fromJson(e.toJson());
      expect(back.jid, e.jid);
      expect(back.label, e.label);
      expect(back.lastUsed, then);
    });

    test('fromJson tolerates missing label + lastUsed', () {
      final e = RouterHistoryEntry.fromJson({'jid': 'a@b'});
      expect(e.jid, 'a@b');
      expect(e.label, isNull);
      // lastUsed defaults to now — just make sure it is set.
      expect(e.lastUsed, isA<DateTime>());
    });
  });
}

// Pins dedupeExtenderList, the puck-list filter that strips the main
// router's own row out of the support-extender RPC response. Worth
// pinning: the legacy fallback used a "model starts with WSQ5"
// heuristic, which silently misbehaves on any mesh whose main router
// isn't a WSQ5x (future WSQ6x, WSQ8x) or whose extender happens to be.

import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/zapi_service.dart';

MeshNode _n(String model) => MeshNode(model: model);

void main() {
  group('dedupeExtenderList with mainRouterModel known', () {
    test('drops the row whose model equals the main router', () {
      final out = dedupeExtenderList(
        [_n('WSQ50'), _n('WSQ20')],
        mainRouterModel: 'WSQ50',
      );
      expect(out.map((n) => n.model), ['WSQ20']);
    });

    test('empty list stays empty', () {
      expect(dedupeExtenderList([], mainRouterModel: 'WSQ50'), isEmpty);
    });

    test('solo main router → empty list (no extenders)', () {
      final out = dedupeExtenderList([_n('WSQ50')], mainRouterModel: 'WSQ50');
      expect(out, isEmpty);
    });

    test('solo extender with different model → kept', () {
      final out = dedupeExtenderList([_n('WSQ20')], mainRouterModel: 'WSQ50');
      expect(out.map((n) => n.model), ['WSQ20']);
    });

    test('two identical extenders collapse to one', () {
      // A two-WSQ20 mesh would otherwise show one puck as two.
      final out = dedupeExtenderList(
        [_n('WSQ50'), _n('WSQ20'), _n('WSQ20')],
        mainRouterModel: 'WSQ50',
      );
      expect(out.map((n) => n.model), ['WSQ20']);
    });

    test('blank/"?" anchor falls back to the legacy heuristic', () {
      // Empty string same as null → legacy path.
      final out = dedupeExtenderList(
        [_n('WSQ50'), _n('WSQ20')],
        mainRouterModel: '',
      );
      expect(out.map((n) => n.model), ['WSQ20']);

      // Literal "?" (how SystemState.fromJson spells "model-name missing").
      final out2 = dedupeExtenderList(
        [_n('WSQ50'), _n('WSQ20')],
        mainRouterModel: '?',
      );
      expect(out2.map((n) => n.model), ['WSQ20']);
    });
  });

  group('dedupeExtenderList legacy heuristic (no mainRouterModel)', () {
    test('drops WSQ5x row when a non-WSQ5x row is present', () {
      final out = dedupeExtenderList([_n('WSQ50'), _n('WSQ20')]);
      expect(out.map((n) => n.model), ['WSQ20']);
    });

    test('lone WSQ50 (no extenders) stays — guards the length>=2 check', () {
      // Limitation of the legacy heuristic: when the router is the
      // only row, we cannot tell it apart from a real extender, so
      // it is returned. The mainRouterModel path above handles this
      // correctly.
      expect(dedupeExtenderList([_n('WSQ50')]).map((n) => n.model), ['WSQ50']);
    });

    test('deduplicates repeated models', () {
      final out = dedupeExtenderList([_n('WSQ20'), _n('WSQ20')]);
      expect(out.map((n) => n.model), ['WSQ20']);
    });
  });

  group('SystemState.model → dedupeExtenderList composition', () {
    test('empty system-state (model = "?") → legacy heuristic engages', () {
      // Regression guard: the overview/mesh screens pass sys.model
      // straight into fetchExtenders(mainRouterModel:). If the
      // system-state read returns an empty object (seen on cold
      // boot before the platform block is populated), sys.model is
      // "?" — which must NOT be used as an exact model anchor,
      // otherwise the legitimate real extenders get kept but the
      // WSQ5x main router does not get filtered out. The fallback
      // path handles this.
      final sys = SystemState.fromJson(const {});
      expect(sys.model, '?');
      final out = dedupeExtenderList(
        [MeshNode(model: 'WSQ50'), MeshNode(model: 'WSQ20')],
        mainRouterModel: sys.model,
      );
      // Legacy heuristic drops the WSQ5x row when a non-WSQ5x is
      // present — same result the caller would see with a known
      // model name of 'WSQ50'.
      expect(out.map((n) => n.model), ['WSQ20']);
    });

    test('populated system-state → exact model match engages', () {
      final sys = SystemState.fromJson({
        'platform': {'model-name': 'WSQ65'},
      });
      // Using an exact model: drop the WSQ65 row, keep WSQ50 as the
      // real extender. This is the case the legacy heuristic gets
      // WRONG (it would drop the WSQ50 extender and keep the main
      // router).
      final out = dedupeExtenderList(
        [MeshNode(model: 'WSQ65'), MeshNode(model: 'WSQ50')],
        mainRouterModel: sys.model,
      );
      expect(out.map((n) => n.model), ['WSQ50']);
    });
  });

  group('MeshNode.toJson', () {
    test('round-trips model, mac and backhaul rssi', () {
      final original = MeshNode(
        model: 'WSQ20',
        mac: 'aa:bb:cc:dd:ee:10',
        backhaulRssi: 85,
      );
      final round = MeshNode.fromJson(original.toJson());
      expect(round.model, original.model);
      expect(round.mac, original.mac);
      expect(round.backhaulRssi, original.backhaulRssi);
    });

    test('omits rssi when backhaulRssi is null, still round-trips', () {
      final original = MeshNode(model: 'WSQ20', mac: 'aa:bb:cc:dd:ee:10');
      final round = MeshNode.fromJson(original.toJson());
      expect(round.model, original.model);
      expect(round.mac, original.mac);
      expect(round.backhaulRssi, isNull);
    });
  });
}

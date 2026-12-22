import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/manage_screen.dart';
import 'package:multy_mobile/security_info.dart';

void main() {
  // Shape read from a WSQ50 on V2.20(ABKJ.8)C0.
  final live = <String, dynamic>{
    'status': 'disabled-by-license-expired',
    'device-identification': {'status': 'enabled'},
    'anti-virus': {'status': 'disabled'},
    'content-filter': {
      'status': 'enabled',
      'redirect-url-after-blocked': '/#/main/blocked',
      'web-category-status': 'enabled',
    },
    'ips': {'status': 'enabled'},
    'ip-reputation': {'status': 'enabled'},
    'application-control': {'status': 'enabled'},
  };

  test('an expired licence reads as off, whatever the feature switches say',
      () {
    final info = SecurityInfo.fromJson(live)!;
    expect(info.licenceExpired, isTrue);
    expect(info.active, isFalse);
    expect(info.summary, 'Off - licence expired');
    expect(info.features.map((f) => f.label), [
      'Device identification',
      'Antivirus',
      'Web content filter',
      'Intrusion prevention',
      'Malicious address blocking',
      'App control',
    ]);
    expect(info.features[1].on, isFalse);
    expect(info.features[2].on, isTrue);
  });

  test('an active service counts the features switched on', () {
    final info = SecurityInfo.fromJson({...live, 'status': 'enabled'})!;
    expect(info.summary, 'On · 5 of 6 features');
  });

  test('unknown feature keys get a readable label', () {
    final info = SecurityInfo.fromJson({
      'status': 'disabled',
      'some-new-thing': {'status': 'enabled'},
    })!;
    expect(info.summary, 'Off');
    expect(info.features.single.label, 'Some new thing');
  });

  test('a body with nothing recognisable is not a security config', () {
    expect(SecurityInfo.fromJson({'enabled': true}), isNull);
  });

  test('unavailable rows say why in one line', () {
    expect(unavailableReason(null), 'Not offered by this router');
    expect(
        unavailableReason(
            'ZapiTransportError: router error 4147: {error-type: rpc}'),
        'Not offered by this router (error 4147)');
    expect(unavailableReason('TimeoutException after 0:01:00.000000'),
        'No reply from the router');
    expect(unavailableReason('ZapiTransportError: empty data in reply: {}'),
        'Not set up on this router');
  });
}

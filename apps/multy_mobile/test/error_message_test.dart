import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/error_view.dart';

void main() {
  test('a refused write names the router code, not the exception', () {
    expect(
        failureMessage("Couldn't save",
            'ZapiTransportError(router error 4991: {error-type: rpc})'),
        "Couldn't save. The router refused it (error 4991).");
  });

  test('transport failures keep their own wording', () {
    expect(routerErrorHeadline('SASL failed: <not-authorized/>'),
        'Router refused the login.');
    expect(routerErrorHeadline('TimeoutException after 0:00:25'),
        'Router took too long to answer.');
    expect(routerErrorHeadline(StateError('boom')),
        'Something went wrong talking to the router.');
  });

  test('a dropped connection is named, and a write says it may have landed',
      () {
    const lost = 'ZapiTransportError(native XMPP failed: no data_model in '
        "reply: <presence from='a@b/c'/>)";
    expect(answerWasLost(lost), isTrue);
    expect(routerErrorHeadline(lost),
        'The connection dropped before the router answered.');
    expect(
        failureMessage("Couldn't save", lost),
        "Couldn't save. The connection dropped before the router answered. "
        'It may still have gone through, refresh to check.');
    expect(answerWasLost('native XMPP failed: Software caused connection abort'),
        isTrue);
    expect(answerWasLost('router error 4991'), isFalse);
  });

  test('no internet is said plainly', () {
    expect(routerErrorHeadline("SocketException: Failed host lookup: 'x'"),
        'No internet connection.');
  });
}

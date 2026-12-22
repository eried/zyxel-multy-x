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
}

import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/core/network/api_endpoint_interceptor.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/transport/web_lan_endpoint.dart';

void main() {
  final lanPage = Uri.parse('$internalApiOrigin/web-client');

  test('defaults to internal LAN WSS URI when no override flag is set', () {
    for (final path in ['/ws/bvdkkh/signal', '/ws/bvdkkh/relay']) {
      expect(
        webLanSocketUri(lanPage, path),
        Uri.parse('wss://172.16.3.28$path'),
      );
    }
  });

  test('rejects invalid or external untrusted HTTPS origins', () {
    for (final origin in [
      'http://172.16.3.28:21114',
      'https://user@172.16.3.28',
      'https://172.16.3.28/path',
      'https://172.16.3.28/?q=x',
      'https://172.16.3.28/#fragment',
      'https://external.example:443/',
    ]) {
      expect(
        webLanSocketUri(lanPage, '/ws/bvdkkh/signal', lanOrigin: origin),
        isNull,
      );
    }
  });

  test('isTrustedLanRelay accepts internal LAN relay paths only', () {
    expect(
      isTrustedLanRelay(lanPage, 'wss://172.16.3.28/ws/bvdkkh/relay'),
      isTrue,
    );
    expect(
      isTrustedLanRelay(lanPage, 'wss://172.16.3.28/ws/bvdkkh/signal'),
      isTrue,
    );
    expect(
      isTrustedLanRelay(lanPage, 'wss://external.example/ws/bvdkkh/relay'),
      isFalse,
    );
  });
}

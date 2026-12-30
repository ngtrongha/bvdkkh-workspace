import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/models/connection_models.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/bvdkkh_remote_connection.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/remote_session_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('RemoteSessionPreferences Tests', () {
    test('persists and restores clean-room session options', () async {
      SharedPreferences.setMockInitialValues({});
      await RemoteSessionPreferences.save({
        'show-remote-cursor': false,
        'image-quality': 'best',
      });
      final loaded = await RemoteSessionPreferences.load();
      expect(loaded['show-remote-cursor'], isFalse);
      expect(loaded['image-quality'], 'best');

      final conn = BvdkkhRemoteConnection(
        const ConnectionConfig(
          peerId: '102938475',
          rendezvousServer: '172.16.3.28',
        ),
        initialOptions: loaded,
      );
      expect(conn.options['show-remote-cursor'], isFalse);
      conn.dispose();
    });
  });
}

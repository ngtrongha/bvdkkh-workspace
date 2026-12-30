import 'package:flutter/material.dart' as fm;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/features/sessions/data/models/session_model.dart';
import 'package:bvdkkh_workspace_admin/features/sessions/data/repositories/session_repository.dart';
import 'package:bvdkkh_workspace_admin/features/sessions/presentation/pages/sessions_page.dart';
import 'package:bvdkkh_workspace_admin/shared/models/paginated_records.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/app_table.dart';

class _Sessions extends SessionRepository {
  _Sessions() : super(DioClient(baseUrl: ''));

  final killed = <int>[];

  @override
  Future<PaginatedRecords<SessionModel>> getSessions({
    int current = 1,
    int size = 10,
    String? username,
    String? deviceCode,
  }) async =>
      PaginatedRecords(
        total: killed.isEmpty ? 1 : 0,
        current: current,
        size: size,
        records: [
          if (killed.isEmpty)
            const SessionModel(
              id: 7,
              username: 'IT',
              deviceCode: '123',
              deviceOs: 'Windows',
              deviceName: 'May tram',
              expired: '2026-11-10 08:00:00',
              createdAt: '2026-11-08 08:00:00',
            ),
        ],
      );

  @override
  Future<bool> killSessions(List<int> ids) async {
    killed.addAll(ids);
    return true;
  }
}

void main() {
  setUpAll(() async {
    final loader = FontLoader('Roboto')
      ..addFont(rootBundle.load('assets/fonts/Inter-Variable.ttf'));
    await loader.load();
  });

  testWidgets('Desktop shared session table preserves disconnect confirmation',
      (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repository = _Sessions();
    getIt.registerSingleton<SessionRepository>(repository);
    addTearDown(() => getIt.unregister<SessionRepository>());
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      localizationsDelegates: const [
        fm.DefaultMaterialLocalizations.delegate,
        fm.DefaultWidgetsLocalizations.delegate,
      ],
      home: const SessionsPage(),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(AppTable), findsOneWidget);
    expect(find.text('IT'), findsOneWidget);
    await tester.tap(find.text('Ngắt phiên'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hủy'));
    await tester.pumpAndSettle();
    expect(repository.killed, isEmpty);
    await tester.tap(find.text('Ngắt phiên'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ngắt kết nối ngay'));
    await tester.pumpAndSettle();
    expect(repository.killed, [7]);
    expect(find.byType(AppTable), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

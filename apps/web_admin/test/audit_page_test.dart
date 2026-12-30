import 'package:flutter/material.dart' as fm;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_theme.dart';
import 'package:bvdkkh_workspace_admin/core/theme/theme_cubit.dart';
import 'package:bvdkkh_workspace_admin/features/audit/data/models/audit_model.dart';
import 'package:bvdkkh_workspace_admin/features/audit/data/models/file_transfer_model.dart';
import 'package:bvdkkh_workspace_admin/features/audit/data/models/wol_log_model.dart';
import 'package:bvdkkh_workspace_admin/features/audit/data/repositories/audit_repository.dart';
import 'package:bvdkkh_workspace_admin/features/audit/presentation/pages/audit_page.dart';
import 'package:bvdkkh_workspace_admin/features/audit/presentation/widgets/audit_detail_dialog.dart';
import 'package:bvdkkh_workspace_admin/features/audit/presentation/widgets/file_transfer_detail_dialog.dart';
import 'package:bvdkkh_workspace_admin/features/audit/presentation/widgets/wol_log_detail_dialog.dart';
import 'package:bvdkkh_workspace_admin/shared/models/paginated_records.dart';

class FakeAuditRepository extends AuditRepository {
  FakeAuditRepository() : super(DioClient(baseUrl: ''));

  final wolRequests = <({int page, String? start, String? end})>[];

  @override
  Future<PaginatedRecords<AuditModel>> getAudits({
    int current = 1,
    int size = 15,
    String? connId,
    String? type,
    String? deviceCode,
    String? ip,
    String? sessionId,
    String? createdAtStart,
    String? createdAtEnd,
  }) async {
    return const PaginatedRecords<AuditModel>(
      total: 1,
      current: 1,
      size: 15,
      records: [
        AuditModel(
          id: 1,
          action: 'login',
          connId: 'conn_1',
          fromId: '987654321',
          toId: '123456789',
          ip: '172.16.3.28',
          createdAt: '2026-03-01 10:00:00',
        ),
      ],
    );
  }

  @override
  Future<PaginatedRecords<FileTransferModel>> getFileTransfers({
    int current = 1,
    int size = 10,
    String? deviceCode,
    String? peerId,
    String? type,
    String? createdAtStart,
    String? createdAtEnd,
  }) async {
    return const PaginatedRecords<FileTransferModel>(
      total: 1,
      current: 1,
      size: 10,
      records: [
        FileTransferModel(
          id: 2,
          deviceCode: '123456789',
          toHostname: 'May dich',
          peerId: '987654321',
          path: '/test/baocao.pdf',
          type: 1,
          createdAt: '2026-03-01 10:00:00',
        ),
      ],
    );
  }

  @override
  Future<PaginatedRecords<WolLogModel>> getWolLogs({
    int current = 1,
    int size = 15,
    String? keyword,
    String? deviceCode,
    String? senderId,
    String? operator,
    String? status,
    String? bootStatus,
    String? createdAtStart,
    String? createdAtEnd,
  }) async {
    wolRequests.add((page: current, start: createdAtStart, end: createdAtEnd));
    return const PaginatedRecords<WolLogModel>(
      total: 1,
      current: 1,
      size: 15,
      records: [
        WolLogModel(
            id: 3,
            deviceCode: '123456789',
            targetHostname: 'May WOL',
            createdAt: '2026-03-01 10:00:00')
      ],
    );
  }
}

void main() {
  testWidgets('Test AuditPage rendering with Davi',
      (WidgetTester tester) async {
    tester.view.physicalSize = const fm.Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    if (getIt.isRegistered<AuditRepository>()) {
      getIt.unregister<AuditRepository>();
    }
    getIt.registerSingleton<AuditRepository>(FakeAuditRepository());

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          localizationsDelegates: const [
            fm.DefaultMaterialLocalizations.delegate,
            fm.DefaultWidgetsLocalizations.delegate,
          ],
          home: const AuditPage(),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    final exception = tester.takeException();
    expect(exception, isNull);
  });

  testWidgets('mobile cards open details and date filter reloads WOL',
      (WidgetTester tester) async {
    tester.view.physicalSize = const fm.Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      getIt.unregister<AuditRepository>();
    });
    if (getIt.isRegistered<AuditRepository>()) {
      getIt.unregister<AuditRepository>();
    }
    final repository = FakeAuditRepository();
    getIt.registerSingleton<AuditRepository>(repository);
    await tester.pumpWidget(
      BlocProvider(
        create: (_) => ThemeCubit(),
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          localizationsDelegates: const [
            fm.DefaultMaterialLocalizations.delegate,
            fm.DefaultWidgetsLocalizations.delegate,
          ],
          home: const AuditPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Phiên điều khiển từ xa'), findsOneWidget);
    await tester.tap(find.text('Phiên điều khiển từ xa'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsWidgets);
    Navigator.of(tester.element(find.byType(Dialog))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Hôm nay'));
    await tester.pumpAndSettle();
    expect(repository.wolRequests.length, 2);
    final request = repository.wolRequests.last;
    final now = DateTime.now();
    expect(request.page, 1);
    expect(
        DateTime.parse(request.start!), DateTime(now.year, now.month, now.day));
    expect(DateTime.parse(request.end!),
        DateTime(now.year, now.month, now.day, 23, 59, 59));

    await tester.drag(find.byType(TabBarView), const fm.Offset(-350, 0));
    await tester.pumpAndSettle();
    expect(find.text('baocao.pdf'), findsOneWidget);
    await tester.tap(find.text('baocao.pdf'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsWidgets);
    Navigator.of(tester.element(find.byType(Dialog))).pop();
    await tester.pumpAndSettle();
    await tester.drag(find.byType(TabBarView), const fm.Offset(-350, 0));
    await tester.pumpAndSettle();
    expect(find.text('May WOL (123456789)'), findsOneWidget);
    await tester.tap(find.text('May WOL (123456789)'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 390.0]) {
    testWidgets('audit details fit at $width with enlarged text',
        (tester) async {
      tester.view.physicalSize = fm.Size(width, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final dialogs = <Widget>[
        const AuditDetailDialog(
            audit: AuditModel(
          id: 1,
          action: 'login',
          connId: 'conn_1',
          fromId: '987654321',
          toId: '123456789',
          ip: '172.16.3.28',
          createdAt: '2026-03-01 10:00:00',
        )),
        const FileTransferDetailDialog(
            transfer: FileTransferModel(
          id: 2,
          deviceCode: '123456789',
          toHostname: 'May dich',
          peerId: '987654321',
          path: '/test/baocao.pdf',
          type: 1,
          createdAt: '2026-03-01 10:00:00',
        )),
        const WolLogDetailDialog(
            log: WolLogModel(
          id: 3,
          deviceCode: '123456789',
          targetHostname: 'May WOL',
          createdAt: '2026-03-01 10:00:00',
        )),
      ];
      for (final dialog in dialogs) {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            localizationsDelegates: const [
              fm.DefaultMaterialLocalizations.delegate,
              fm.DefaultWidgetsLocalizations.delegate,
            ],
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.3),
              ),
              child: child!,
            ),
            home: Scaffold(body: Center(child: dialog)),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '${dialog.runtimeType}');
      }
    });
  }
}

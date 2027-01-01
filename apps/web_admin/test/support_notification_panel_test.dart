// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/core/security/app_permissions.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/models/login_model.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/repositories/auth_repository.dart';
import 'package:bvdkkh_workspace_admin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:bvdkkh_workspace_admin/features/support/data/models/support_ticket_model.dart';
import 'package:bvdkkh_workspace_admin/features/support/data/repositories/support_ticket_repository.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/support_ticket_manager.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/notification_permission.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/notification_platform.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/widgets/support_notification_panel.dart';

class PanelRepository extends SupportTicketRepository {
  PanelRepository() : super(DioClient());
  int feedCalls = 0;
  bool offline = false;
  @override
  Future<Map<String, dynamic>> getFeed({int? sinceId}) async {
    feedCalls++;
    if (offline) throw StateError('offline');
    return {
      'code': 200,
      'data': sinceId == 0
          ? [
              {'id': 1, 'hostname': 'PC-01', 'description': 'Máy in bị lỗi'}
            ]
          : [],
      'next_since_id': sinceId == null ? 0 : 1,
      'has_more': false,
      'open_count': sinceId == null ? 0 : 1,
    };
  }

  @override
  Future<Map<String, dynamic>> getTickets(
          {int page = 1,
          int pageSize = 20,
          String? status,
          String? search}) async =>
      {
        'list': <SupportTicketModel>[],
        'total': 0,
        'open_count': 0,
        'in_progress_count': 0,
      };
}

class PanelAuthBloc extends AuthBloc {
  PanelAuthBloc() : super(AuthRepository(DioClient()));
  void authenticate({bool admin = true}) => emit(AuthAuthenticated(
      userInfo: UserInfo(
          userId: admin ? 2 : 3,
          userName: admin ? 'it' : 'staff',
          isAdmin: admin,
          roles: const [],
          buttons: const [],
          permissions: admin
              ? const [
                  AppPermissions.usersManage,
                  AppPermissions.departmentsManage,
                  AppPermissions.positionsManage,
                  AppPermissions.supportManage,
                  AppPermissions.devicesView,
                  AppPermissions.devicesControl,
                ]
              : const [])));
  void signOut() => emit(AuthUnauthenticated());
}

class RecordingNotificationPlatform extends NotificationPlatform {
  RecordingNotificationPlatform({required super.permission});

  final delivered = <int>[];

  @override
  Future<void> show(String title, String body, int id) async {
    delivered.add(id);
  }
}

void main() {
  testWidgets('closed notification menu delivers tickets and stops at logout',
      (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repo = PanelRepository();
    final manager = SupportTicketManager(repo);
    final auth = PanelAuthBloc()..authenticate();
    final platform = RecordingNotificationPlatform(
      permission: NotificationPermission(
        secureContext: true,
        supported: true,
        topLevel: true,
        readPermission: () => 'default',
        requestPermission: () async => 'default',
      ),
    );
    getIt.registerSingleton<SupportTicketRepository>(repo);
    getIt.registerSingleton<SupportTicketManager>(manager);
    await tester.pumpWidget(BlocProvider<AuthBloc>.value(
        value: auth,
        child: MaterialApp(
            theme: ThemeData(splashFactory: NoSplash.splashFactory),
            home: Scaffold(
                body: SupportNotificationPanel(
              notificationPlatform: platform,
            )))));
    await tester.pump();
    expect(find.text('Bật thông báo'), findsNothing);
    expect(find.textContaining('Yêu cầu mới'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(platform.delivered, [1]);
    expect(find.textContaining('Yêu cầu mới'), findsNothing);
    await tester.tap(find.byTooltip('Âm thanh và thông báo IT'));
    await tester.pumpAndSettle();
    expect(find.text('Yêu cầu mới #1 • PC-01'), findsOneWidget);
    expect(find.text('Máy in bị lỗi'), findsOneWidget);
    expect(find.text('Mở yêu cầu'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Bỏ qua'));
    await tester.pump();
    expect(find.textContaining('Yêu cầu mới'), findsNothing);
    repo.offline = true;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.textContaining('Mất kết nối'), findsOneWidget);
    auth.signOut();
    await tester.pump();
    final calls = repo.feedCalls;
    await tester.pump(const Duration(seconds: 10));
    expect(repo.feedCalls, calls);
    expect(find.text('Bật thông báo'), findsNothing);
    auth.authenticate(admin: false);
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(repo.feedCalls, calls);
    await tester.pumpWidget(const SizedBox.shrink());
    manager.dispose();
    await tester.runAsync(() async {
      await auth.close();
      await getIt.reset();
    });
  });

  testWidgets(
      'permission button requests once and updates after grant or revoke',
      (tester) async {
    var current = 'default';
    var requests = 0;
    final answer = Completer<String>();
    final platform = NotificationPlatform(
        permission: NotificationPermission(
      secureContext: true,
      supported: true,
      topLevel: true,
      readPermission: () => current,
      requestPermission: () {
        requests++;
        return answer.future;
      },
    ));
    final dispose = await mountPermissionPanel(tester, platform);
    await tester.tap(find.text('Bật thông báo'));
    await tester.pump();
    expect(requests, 1);
    final button = tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'Đang xin quyền…'));
    expect(button.onPressed, isNull);
    current = 'granted';
    answer.complete('granted');
    await tester.pump();
    expect(
        find.textContaining('Đã cấp quyền thông báo hệ thống'), findsOneWidget);
    expect(find.text('Đã bật'), findsOneWidget);
    current = 'denied';
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('Hướng dẫn'), findsOneWidget);
    expect(requests, 1);
    await dispose();
  });

  testWidgets(
      'blocked permission opens guidance and refreshes after user allows it',
      (tester) async {
    var current = 'denied';
    var requests = 0;
    final platform = NotificationPlatform(
        permission: NotificationPermission(
      secureContext: true,
      supported: true,
      topLevel: true,
      readPermission: () => current,
      requestPermission: () async {
        requests++;
        return 'granted';
      },
    ));
    final dispose = await mountPermissionPanel(tester, platform);
    expect(find.textContaining('Trình duyệt đang chặn'), findsOneWidget);
    await tester.tap(find.text('Hướng dẫn'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('Cài đặt trang web'), findsOneWidget);
    expect(requests, 0);
    current = 'granted';
    await tester.tap(find.text('Kiểm tra lại'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(
        find.textContaining('Đã cấp quyền thông báo hệ thống'), findsOneWidget);
    expect(find.text('Đã bật'), findsOneWidget);
    await dispose();
  });

  testWidgets(
      'insecure page explains HTTPS without pretending permission was granted',
      (tester) async {
    var requests = 0;
    final platform = NotificationPlatform(
        permission: NotificationPermission(
      secureContext: false,
      supported: false,
      topLevel: true,
      readPermission: () => 'default',
      requestPermission: () async {
        requests++;
        return 'granted';
      },
    ));
    final dispose = await mountPermissionPanel(tester, platform);
    expect(find.textContaining('Cần HTTPS'), findsOneWidget);
    await tester.tap(find.text('Hướng dẫn'));
    await tester.pumpAndSettle();
    expect(find.textContaining('chứng chỉ hợp lệ'), findsOneWidget);
    expect(requests, 0);
    expect(find.textContaining('Đã cấp quyền'), findsNothing);
    await tester.tap(find.text('Đóng'));
    await tester.pumpAndSettle();
    await dispose();
  });
}

Future<Future<void> Function()> mountPermissionPanel(
    WidgetTester tester, NotificationPlatform platform) async {
  final repo = PanelRepository();
  final manager = SupportTicketManager(repo);
  final auth = PanelAuthBloc()..authenticate();
  getIt.registerSingleton<SupportTicketRepository>(repo);
  getIt.registerSingleton<SupportTicketManager>(manager);
  await tester.pumpWidget(BlocProvider<AuthBloc>.value(
      value: auth,
      child: MaterialApp(
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          home: Scaffold(
              body:
                  SupportNotificationPanel(notificationPlatform: platform)))));
  await tester.pump();
  await tester.tap(find.byTooltip('Âm thanh và thông báo IT'));
  await tester.pumpAndSettle();
  return () async {
    await tester.pumpWidget(const SizedBox.shrink());
    manager.dispose();
    await tester.runAsync(() async {
      await auth.close();
      await getIt.reset();
    });
  };
}

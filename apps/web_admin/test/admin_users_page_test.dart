import 'package:flutter/material.dart' as fm;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_theme.dart';
import 'package:bvdkkh_workspace_admin/core/theme/theme_cubit.dart';
import 'package:bvdkkh_workspace_admin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/floating_session_manager.dart';
import 'package:bvdkkh_workspace_admin/features/support/data/repositories/support_ticket_repository.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/support_ticket_manager.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/widgets/support_notification_panel.dart';
import 'package:bvdkkh_workspace_admin/features/users/data/repositories/user_repository.dart';
import 'package:bvdkkh_workspace_admin/features/users/presentation/pages/users_page.dart';
import 'package:bvdkkh_workspace_admin/features/users/presentation/widgets/user_form_dialog.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/admin_scaffold.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/responsive_layouts.dart';

import 'support_notification_panel_test.dart'
    show PanelAuthBloc, PanelRepository;
import 'users_page_test.dart' show FakeUserRepository;

void main() {
  setUpAll(() async {
    final font = FontLoader('Inter')
      ..addFont(rootBundle.load('assets/fonts/Inter-Variable.ttf'));
    await font.load();
  });

  for (final size in [
    const Size(1366, 768),
    const Size(1920, 1080),
    const Size(390, 844),
  ]) {
    testWidgets('notifications leave add account accessible at $size',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final support = PanelRepository();
      final tickets = SupportTicketManager(support);
      final sessions = FloatingSessionManager();
      final auth = PanelAuthBloc()..authenticate();
      getIt.registerSingleton<UserRepository>(FakeUserRepository());
      getIt.registerSingleton<SupportTicketRepository>(support);
      getIt.registerSingleton<SupportTicketManager>(tickets);
      getIt.registerSingleton<FloatingSessionManager>(sessions);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        tickets.dispose();
        sessions.dispose();
        await auth.close();
        await getIt.reset();
      });
      await tester.pumpWidget(MultiBlocProvider(
        providers: [
          BlocProvider<AuthBloc>.value(value: auth),
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme.copyWith(
            textTheme: AppTheme.lightTheme.textTheme.apply(fontFamily: 'Inter'),
            elevatedButtonTheme: ElevatedButtonThemeData(
              style: AppTheme.lightTheme.elevatedButtonTheme.style?.copyWith(
                textStyle: const WidgetStatePropertyAll(TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                )),
              ),
            ),
            outlinedButtonTheme: OutlinedButtonThemeData(
              style: AppTheme.lightTheme.outlinedButtonTheme.style?.copyWith(
                textStyle: const WidgetStatePropertyAll(TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                )),
              ),
            ),
          ),
          localizationsDelegates: const [
            fm.DefaultMaterialLocalizations.delegate,
            fm.DefaultWidgetsLocalizations.delegate,
          ],
          home: const AdminScaffold(
            currentRoute: '/users',
            child: UsersPage(),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final addAccount = find.text('Thêm tài khoản');
      expect(find.byType(SupportNotificationPanel), findsOneWidget);
      expect(find.textContaining('Yêu cầu đang chờ:'), findsNothing);
      expect(
        find.ancestor(
            of: addAccount, matching: find.byType(ResponsiveFilterBar)),
        findsOneWidget,
      );
      expect(addAccount.hitTestable(), findsOneWidget);
      if (size.width >= 1366) {
        expect(find.text('Lọc').hitTestable(), findsOneWidget);
        expect(find.text('Đặt lại').hitTestable(), findsOneWidget);
        expect(
          tester.getCenter(addAccount).dy,
          closeTo(tester.getCenter(find.text('Lọc')).dy, 2),
        );
      }
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Yêu cầu mới #1 • PC-01'), findsNothing);
      expect(addAccount.hitTestable(), findsOneWidget);
      await tester.tap(addAccount);
      await tester.pumpAndSettle();
      expect(find.byType(UserFormDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

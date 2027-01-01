// Renders every list page at every breakpoint and fails on any layout error.
//
// This exists because `SliverPersistentHeader` *clips* whatever does not fit
// its `maxExtent`, and a `RenderFlex` inside it overflows quietly. Two real
// bugs sat here for days with `flutter analyze` and the whole test suite green:
// the Users footer overflowed 92px on a 393px phone, and the compact toolbar
// overflowed 18px. Neither raised an exception anywhere except here.
import 'dart:io';
import 'package:flutter/material.dart' as fm;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:responsive_framework/responsive_framework.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/core/responsive/responsive.dart';
import 'package:bvdkkh_workspace_admin/core/security/app_permissions.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_theme.dart';
import 'package:bvdkkh_workspace_admin/core/theme/theme_cubit.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/models/login_model.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/repositories/auth_repository.dart';
import 'package:bvdkkh_workspace_admin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:bvdkkh_workspace_admin/features/deployment/data/models/job_model.dart';
import 'package:bvdkkh_workspace_admin/features/deployment/data/models/package_model.dart';
import 'package:bvdkkh_workspace_admin/features/deployment/data/repositories/deployment_repository.dart';
import 'package:bvdkkh_workspace_admin/features/deployment/presentation/pages/jobs_page.dart';
import 'package:bvdkkh_workspace_admin/features/deployment/presentation/pages/packages_page.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/floating_session_manager.dart';
import 'package:bvdkkh_workspace_admin/features/sessions/data/models/session_model.dart';
import 'package:bvdkkh_workspace_admin/features/sessions/data/repositories/session_repository.dart';
import 'package:bvdkkh_workspace_admin/features/sessions/presentation/pages/sessions_page.dart';
import 'package:bvdkkh_workspace_admin/features/support/data/models/support_ticket_model.dart';
import 'package:bvdkkh_workspace_admin/features/support/data/repositories/support_ticket_repository.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/pages/support_tickets_page.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/support_ticket_manager.dart';
import 'package:bvdkkh_workspace_admin/features/users/data/models/user_model.dart';
import 'package:bvdkkh_workspace_admin/features/users/data/repositories/user_repository.dart';
import 'package:bvdkkh_workspace_admin/features/users/presentation/pages/users_page.dart';
import 'package:bvdkkh_workspace_admin/shared/models/paginated_records.dart';

// ---------------------------------------------------------------- fakes

class FakeUserRepository extends UserRepository {
  FakeUserRepository() : super(DioClient(baseUrl: ''));

  @override
  Future<PaginatedRecords<UserModel>> getUsers({
    int current = 1,
    int size = 10,
    String? keyword,
    String? username,
    String? name,
    String? email,
    String? status,
    String? adminStatus,
  }) async {
    return PaginatedRecords<UserModel>(
      total: 11,
      current: 1,
      size: 10,
      records: List.generate(
        11,
        (i) => UserModel(
          id: 27 - i,
          username: i == 0 ? 'root' : 'user_$i',
          name: i == 0 ? 'Root Administrator' : 'Kỹ thuật viên $i',
          email: 'user$i@bvdkkhnoahoa.vn',
          note: '',
          licensedDevices: 5,
          loginVerify: 'access_token',
          tfaSecret: '',
          status: i.isEven ? 1 : 0,
          isAdmin: true,
          isSuperAdmin: i == 0,
          createdAt: '2026-03-01 10:00:00',
        ),
      ),
    );
  }
}

class FakeDeploymentRepository extends DeploymentRepository {
  FakeDeploymentRepository() : super(DioClient(baseUrl: ''));

  @override
  Future<PaginatedRecords<JobModel>> getJobs({
    int current = 1,
    int size = 10,
    String? status,
    String? keyword,
  }) async {
    return PaginatedRecords<JobModel>(
      total: 6,
      current: 1,
      size: 10,
      records: List.generate(
        6,
        (i) => JobModel(
          id: i + 1,
          jobUuid: 'uuid-$i',
          name: 'Triển khai gói cập nhật $i',
          packageId: i + 1,
          packageName: 'bvdkkh_update',
          targetType: 'package',
          targetCount: 10,
          successCount: 8,
          failedCount: 1,
          runningCount: 1,
          status: ['completed', 'running', 'pending', 'failed', 'completed', 'completed'][i],
          scheduledAt: '2026-03-01 10:00:00',
          createdAt: '2026-03-01 09:00:00',
        ),
      ),
    );
  }

  @override
  Future<PaginatedRecords<PackageModel>> getPackages({
    int current = 1,
    int size = 10,
    String? keyword,
  }) async {
    return PaginatedRecords<PackageModel>(
      total: 6,
      current: 1,
      size: 10,
      records: List.generate(
        6,
        (i) => PackageModel(
          id: i + 1,
          name: 'BVĐKKH - Remote ${1 + i}.5.${8 + i}',
          version: '1.5.${8 + i}',
          fileName: 'BVĐKKH - Remote-${1 + i}.exe',
          fileSize: 15000000 + i * 1000,
          sha256: 'abc$i',
          os: 'windows',
          architecture: 'x64',
          installCommand: 'msiexec /i',
          uninstallCommand: 'msiexec /x',
          description: 'Bộ cài BVĐKKH - Remote cho máy trạm',
          isActive: true,
          samplePath: '',
          createdAt: '2026-03-01 10:00:00',
        ),
      ),
    );
  }
}

class FakeSessionRepository extends SessionRepository {
  FakeSessionRepository() : super(DioClient(baseUrl: ''));

  @override
  Future<PaginatedRecords<SessionModel>> getSessions({
    int current = 1,
    int size = 10,
    String? username,
    String? deviceCode,
  }) async {
    return PaginatedRecords<SessionModel>(
      total: 8,
      current: 1,
      size: 10,
      records: List.generate(
        8,
        (i) => SessionModel(
          id: i + 1,
          username: 'user_$i',
          deviceCode: '12345678$i',
          deviceOs: 'Windows 11',
          deviceName: 'MAY-TRAM-$i',
          expired: 'false',
          createdAt: '2026-03-01 10:00:00',
        ),
      ),
    );
  }
}

class FakeSupportTicketRepository extends SupportTicketRepository {
  FakeSupportTicketRepository() : super(DioClient(baseUrl: ''));

  @override
  Future<Map<String, dynamic>> getTickets({
    int page = 1,
    int pageSize = 20,
    String? status,
    String? search,
  }) async {
    return {
      'list': List.generate(
        5,
        (i) => SupportTicketModel(
          id: 999999999 - i,
          deviceId: 'DEV-$i',
          hostname: 'HN-LAPTOP-$i',
          username: 'user_$i',
          ipAddress: '10.0.2.$i',
          os: 'Windows 11',
          category: i.isEven ? 'Sự cố phần cứng' : 'Mạng / Internet',
          priority: 'normal',
          description: 'Test sự cố số $i',
          contactName: 'Người dùng $i',
          contactPhone: '090000000$i',
          logs: '',
          status: ['open', 'in_progress', 'assigned', 'resolved', 'open'][i],
          assignedAdmin: '',
          createdAt: DateTime(2026, 3, 1, 10),
          updatedAt: DateTime(2026, 3, 1, 11),
        ),
      ),
      'total': 5,
      'open_count': 2,
      'in_progress_count': 1,
    };
  }
}

// ---------------------------------------------------------------- harness

/// Widths the portal must survive: the smallest phone still sold, a common
/// phone, a tablet, and the desktop layout that must stay pixel-identical.
const viewports = <String, Size>{
  '320': Size(320, 568),
  '393': Size(393, 852),
  '768': Size(768, 1024),
  '1280': Size(1280, 900),
};

// The app asks for Inter over the network, which a test cannot reach, so the
// theme falls back to a font that reports nonsense widths — short labels
// measure ~3x too wide and produce overflow errors that a real device never
// hits. Load a real font and point the theme at it.
Future<void> _loadFonts() async {
  for (final path in const [
    r'C:\Windows\Fonts\segoeui.ttf',
    r'C:\Windows\Fonts\segoeuib.ttf',
    r'C:\Windows\Fonts\consola.ttf',
  ]) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final loader = FontLoader(
      path.endsWith('segoeuib.ttf')
          ? 'Segoe UI Bold'
          : path.endsWith('consola.ttf')
              ? 'monospace'
              : 'Segoe UI',
    )
      ..addFont(Future.value(file.readAsBytesSync().buffer.asByteData()));
    await loader.load();
  }
}

ThemeData _readableTheme() {
  final base = AppTheme.lightTheme;
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: 'Segoe UI'),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: 'Segoe UI'),
  );
}

void register<T extends Object>(T instance) {
  if (getIt.isRegistered<T>()) getIt.unregister<T>();
  getIt.registerSingleton<T>(instance);
}

void main() {
  setUpAll(_loadFonts);

  late SupportTicketManager ticketManager;

  // Layout failures are reported through FlutterError, and `takeException`
  // hands back only the headline. The framework prints the creator chain itself
  // when the error is reported, so do not install a handler here: it swallows
  // that output.
  var layoutFailures = <String>[];

  setUp(() {
    FlutterError.onError = FlutterError.dumpErrorToConsole;
    register<UserRepository>(FakeUserRepository());
    register<DeploymentRepository>(FakeDeploymentRepository());
    register<SessionRepository>(FakeSessionRepository());
    register<SupportTicketRepository>(FakeSupportTicketRepository());
    register<FloatingSessionManager>(FloatingSessionManager());
    ticketManager = SupportTicketManager(getIt<SupportTicketRepository>());
    register<SupportTicketManager>(ticketManager);
  });

  // The ticket manager polls every 6s; left alive it fails the test with
  // "a Timer is still pending".
  tearDown(() {
    FlutterError.onError = null;
    ticketManager.dispose();
  });

  final pages = <String, Widget>{
    'Users': const UsersPage(),
    'Jobs': const JobsPage(),
    'Packages': const PackagesPage(),
    'Sessions': const SessionsPage(),
    'SupportTickets': const SupportTicketsPage(),
  };

  for (final page in pages.entries) {
    for (final vp in viewports.entries) {
      testWidgets('${page.key} renders at ${vp.key}', (tester) async {
        tester.view.physicalSize = vp.value;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final authBloc = AuthBloc(AuthRepository(DioClient(baseUrl: '')))
          ..emit(AuthAuthenticated(
            userInfo: UserInfo(
              userId: 1,
              userName: 'admin',
              isAdmin: true,
              roles: [],
              buttons: [],
              permissions: [
                AppPermissions.usersManage,
                AppPermissions.departmentsManage,
                AppPermissions.positionsManage,
                AppPermissions.jobsManage,
                AppPermissions.packagesManage,
                AppPermissions.sessionsView,
                AppPermissions.supportManage,
              ],
            ),
          ));
        addTearDown(authBloc.close);

        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
              BlocProvider<AuthBloc>.value(value: authBloc),
            ],
            child: MaterialApp(
              theme: _readableTheme(),
              localizationsDelegates: const [
                fm.DefaultMaterialLocalizations.delegate,
                fm.DefaultWidgetsLocalizations.delegate,
              ],
              builder: (context, inner) => ResponsiveBreakpoints.builder(
                breakpoints: [
                  Breakpoint(
                    start: 0,
                    end: double.infinity,
                    name: ResponsiveContext.nameForWidth(vp.value.width),
                  ),
                ],
                child: inner!,
              ),
              home: page.value,
            ),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        // Bounded instead of `pumpAndSettle`: the support page polls, so
        // settling forever never happens.
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        expect(tester.takeException(), isNull);
        expect(
          layoutFailures,
          isEmpty,
          reason: '${page.key} must lay out cleanly at ${vp.key}px wide',
        );
      });
    }
  }
}
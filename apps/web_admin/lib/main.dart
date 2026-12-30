import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:material_ui/material_ui.dart';
import 'package:responsive_framework/responsive_framework.dart';
import 'package:toastification/toastification.dart';
import 'package:url_strategy/url_strategy.dart';
import 'core/di/injection.dart';
import 'core/responsive/app_breakpoints.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_colors.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_cubit.dart';
import 'features/auth/data/client_login_stub.dart'
    if (dart.library.js_interop) 'features/auth/data/client_login_web.dart';
import 'features/auth/data/repositories/auth_repository.dart';
import 'features/auth/presentation/bloc/auth_bloc.dart';
import 'features/support/presentation/pages/support_tv_page.dart';

void main() async {
  if (kIsWeb && Uri.base.path == '/support-tv') {
    runApp(MaterialApp(
      title: 'TV Điều phối CNTT | BVĐK Khánh Hòa',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        fontFamily: 'Inter TV',
        colorScheme: const ColorScheme.light(
          primary: AppColors.lightPrimaryDark,
          surface: AppColors.lightSurface,
        ),
      ),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('vi'), Locale('en')],
      home: const SupportTvPage(),
    ));
    return;
  }

  final clientTicket = takeClientLoginTicket();
  setPathUrlStrategy();
  WidgetsFlutterBinding.ensureInitialized();
  configureDependencies();
  if (clientTicket != null) {
    await getIt<AuthRepository>().exchangeClientTicket(clientTicket);
  }
  runApp(const BvdkkhAdminApp());
}

class BvdkkhAdminApp extends StatelessWidget {
  const BvdkkhAdminApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ToastificationWrapper(
      child: MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(
            create: (context) => ThemeCubit(),
          ),
          BlocProvider<AuthBloc>.value(
            value: getIt<AuthBloc>()..add(AuthCheckRequested()),
          ),
        ],
        child: BlocBuilder<ThemeCubit, ThemeMode>(
          builder: (context, themeMode) {
            return MaterialApp.router(
              title: 'BVDKKH Workspace Admin',
              debugShowCheckedModeBanner: false,
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: themeMode,
              routerConfig: appRouter,
              builder: (context, child) => ResponsiveBreakpoints.builder(
                breakpoints: kAppBreakpoints,
                child: child ?? const SizedBox.shrink(),
              ),
              localizationsDelegates: [
                ...GlobalMaterialLocalizations.delegates,
                fl.GlobalMaterialLocalizations.delegate,
                fl.GlobalWidgetsLocalizations.delegate,
                fl.GlobalCupertinoLocalizations.delegate,
              ],

              supportedLocales: const [
                Locale('vi'),
                Locale('en'),
              ],
            );
          },
        ),
      ),
    );
  }
}

import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_theme.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/app_dropdown.dart';

void main() {
  testWidgets('Test AppDropdown tap and open overlay',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        locale: const Locale('vi'),
        supportedLocales: const [
          Locale('vi'),
          Locale('en'),
        ],
        localizationsDelegates: [
          ...GlobalMaterialLocalizations.delegates,
          fl.GlobalMaterialLocalizations.delegate,
          fl.GlobalWidgetsLocalizations.delegate,
          fl.GlobalCupertinoLocalizations.delegate,
        ],




        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 200,
              child: AppDropdown<AppDropdownItem<String>>.search(
                items: const [
                  AppDropdownItem(value: '', label: 'Tất cả nhóm'),
                  AppDropdownItem(value: '1', label: 'Item 1'),
                  AppDropdownItem(value: '2', label: 'Item 2'),
                ],
                initialItem: const AppDropdownItem(value: '', label: 'Tất cả nhóm'),
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    expect(find.byType(AppDropdown<AppDropdownItem<String>>), findsOneWidget);

    // Tap to open the dropdown
    await tester.tap(find.byType(AppDropdown<AppDropdownItem<String>>));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    final exception = tester.takeException();
    expect(exception, isNull);
  });
}


import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/bvdkkh_remote_connection.dart';
import 'package:bvdkkh_workspace_admin/features/remote/presentation/bloc/remote_session_bloc.dart';
import 'package:bvdkkh_workspace_admin/features/remote/presentation/bloc/remote_session_event.dart';
import 'package:bvdkkh_workspace_admin/features/remote/presentation/bloc/remote_session_state.dart';
import 'package:bvdkkh_workspace_admin/features/remote/presentation/widgets/remote_quality_dialog.dart';
import 'package:bvdkkh_workspace_admin/features/remote/presentation/widgets/remote_toolbar.dart';

class _ToolbarBloc extends RemoteSessionBloc {
  final events = <RemoteSessionEvent>[];

  @override
  RemoteSessionState get state => const RemoteSessionState(
        status: ConnectionStatus.connected,
        peerId: 'PC-KE-TOAN-01',
      );

  @override
  void add(RemoteSessionEvent event) => events.add(event);
}

void main() {
  for (final width in [320.0, 390.0, 900.0, 1050.0, 1280.0, 1440.0]) {
    testWidgets('toolbar fits $width px and ends only its own session',
        (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final bloc = _ToolbarBloc();
      addTearDown(bloc.close);
      var ended = false;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: BlocProvider<RemoteSessionBloc>.value(
            value: bloc,
            child: Column(children: [
              RemoteToolbar(
                onEndSession: () => ended = true,
                onToggleChat: () {},
                isChatOpen: false,
                onToggleKeyboard: () {},
              ),
            ]),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Kết thúc phiên'));
      expect(ended, isTrue);
      expect(bloc.events, isEmpty);

      await tester.tap(find.byTooltip('Chất lượng hình ảnh'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(RemoteQualityDialog), findsOneWidget);
      await tester.tap(find.text('Hủy'));
      await tester.pumpAndSettle();
      expect(bloc.events, isEmpty);

      await tester.tap(find.byTooltip('Chất lượng hình ảnh'));
      await tester.pumpAndSettle();
      final quality =
          tester.widget<Slider>(find.byKey(const Key('custom-quality-slider')));
      quality.onChanged!(76);
      await tester.pump();
      final fps =
          tester.widget<Slider>(find.byKey(const Key('custom-fps-slider')));
      fps.onChanged!(48);
      await tester.pump();
      await tester.ensureVisible(find.text('Áp dụng'));
      await tester.tap(find.text('Áp dụng'));
      await tester.pumpAndSettle();
      expect(
        bloc.events.single,
        const RemoteSessionSetQuality(
          'custom',
          customQuality: 76,
          fps: 48,
          adaptiveBitrate: true,
          maxWidth: 0,
          codec: 'auto',
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('quality dialog restores the current custom settings',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: RemoteQualityDialog(options: {
          'image-quality': 'custom',
          'custom-image-quality': 83,
          'custom-fps': 60,
        }),
      ),
    ));
    expect(find.text('Độ nét hình ảnh · 83%'), findsOneWidget);
    expect(find.text('Giới hạn khung hình · 60 FPS'), findsOneWidget);
    expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Tùy chỉnh'))
            .selected,
        isTrue);
  });
}

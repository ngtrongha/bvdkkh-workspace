import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/models/staff_user.dart';
import '../../auth/providers/auth_providers.dart';
import '../domain/remote_models.dart';
import '../providers/remote_directory_provider.dart';
import '../providers/remote_session_provider.dart';
import 'local_workstation_remote_card.dart';
import 'remote_file_transfer_pane.dart';
import 'support_ticket_dialog.dart';

class RemoteWorkspaceScreen extends HookConsumerWidget {
  const RemoteWorkspaceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final p = context.palette;

    // Non-IT users still see their own workstation Remote ID, temp password, and status;
    // outbound control stays fail-closed matching server-side `devices:control` RBAC.
    if (!(auth.user?.canControlRemoteDevices ?? false)) {
      return ColoredBox(
        color: p.canvas,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const LocalWorkstationRemoteCard(onDarkSurface: false),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: p.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: p.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.lock_outline,
                              size: 18,
                              color: p.inkSecondary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Tài khoản của bạn chưa được cấp quyền điều khiển máy trạm từ xa (devices:control).',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: p.inkSecondary,
                                  height: 1.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton.icon(
                            onPressed: () =>
                                showSupportTicketDialog(context, ref),
                            icon: const Icon(
                              Icons.support_agent_outlined,
                              size: 18,
                            ),
                            label: const Text('Báo sự cố CNTT (F8)'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final dir = ref.watch(remoteDirectoryProvider);
    final ws = ref.watch(remoteSessionProvider);
    final quickCtrl = useTextEditingController();

    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(remoteDirectoryProvider.notifier).refreshDevices();
      });
      return null;
    }, const []);

    final active = ws.activeSession;

    return Row(
      children: [
        SizedBox(
          width: 320,
          child: Material(
            color: p.surface,
            child: Column(
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(12, 12, 12, 0),
                  child: LocalWorkstationRemoteCard(
                    onDarkSurface: false,
                    compact: true,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Điều khiển từ xa',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: p.inkPrimary,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Làm mới danh sách',
                            icon: const Icon(Icons.refresh, size: 18),
                            onPressed: () => ref
                                .read(remoteDirectoryProvider.notifier)
                                .refreshDevices(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: quickCtrl,
                              decoration: const InputDecoration(
                                isDense: true,
                                hintText: 'Nhập mã máy (device_code)',
                              ),
                              onSubmitted: (v) {
                                if (v.trim().isNotEmpty) {
                                  ref
                                      .read(remoteSessionProvider.notifier)
                                      .connectByDeviceCode(v.trim());
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 6),
                          FilledButton(
                            onPressed: () {
                              final code = quickCtrl.text.trim();
                              if (code.isNotEmpty) {
                                ref
                                    .read(remoteSessionProvider.notifier)
                                    .connectByDeviceCode(code);
                              }
                            },
                            child: const Text('Kết nối'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        decoration: const InputDecoration(
                          isDense: true,
                          prefixIcon: Icon(Icons.search, size: 18),
                          hintText: 'Lọc theo tên máy, khoa, IP',
                        ),
                        onChanged: (v) => ref
                            .read(remoteDirectoryProvider.notifier)
                            .setQuery(v),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: dir.loading
                      ? const Center(child: CircularProgressIndicator())
                      : ListView.builder(
                          itemCount: dir.filtered.length,
                          itemBuilder: (_, idx) {
                            final d = dir.filtered[idx];
                            return ListTile(
                              dense: true,
                              leading: Icon(
                                Icons.desktop_windows_outlined,
                                color: d.isOnline
                                    ? AppTheme.leafGreen
                                    : p.inkMuted,
                              ),
                              title: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      d.hostname.isNotEmpty
                                          ? d.hostname
                                          : d.deviceCode,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (d.isVip)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: p.crimsonDot.withValues(
                                          alpha: 0.12,
                                        ),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        'VIP',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: p.crimsonInk,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              subtitle: Text(
                                '${d.deviceCode}${d.note.isNotEmpty ? ' · ${d.note}' : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: () => ref
                                  .read(remoteSessionProvider.notifier)
                                  .connectByDeviceCode(
                                    d.deviceCode,
                                    displayName: d.hostname,
                                  ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: Column(
            children: [
              if (ws.sessions.isNotEmpty)
                Container(
                  height: 44,
                  color: p.surface,
                  child: Row(
                    children: [
                      Expanded(
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: ws.sessions.values.map((s) {
                            final isSel = s.targetDeviceCode == ws.activeTarget;
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 6,
                              ),
                              child: InputChip(
                                selected: isSel,
                                label: Text(
                                  s.displayName.isNotEmpty
                                      ? s.displayName
                                      : s.targetDeviceCode,
                                ),
                                onPressed: () => ref
                                    .read(remoteSessionProvider.notifier)
                                    .selectSession(s.targetDeviceCode),
                                onDeleted: () => ref
                                    .read(remoteSessionProvider.notifier)
                                    .disconnectSession(s.targetDeviceCode),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      if (active != null) ...[
                        IconButton(
                          tooltip: active.audioMuted
                              ? 'Bật âm thanh'
                              : 'Tắt âm thanh',
                          icon: Icon(
                            active.audioMuted
                                ? Icons.volume_off_outlined
                                : Icons.volume_up_outlined,
                            size: 18,
                          ),
                          onPressed: () => ref
                              .read(remoteSessionProvider.notifier)
                              .toggleMute(active.targetDeviceCode),
                        ),
                        IconButton(
                          tooltip: 'Truyền tệp tin',
                          icon: const Icon(Icons.folder_copy_outlined, size: 18),
                          onPressed: () => ref
                              .read(remoteSessionProvider.notifier)
                              .toggleFileTransfer(),
                        ),
                        IconButton(
                          tooltip: 'Ctrl+Alt+Del',
                          icon: const Icon(Icons.keyboard_outlined, size: 18),
                          onPressed: () => ref
                              .read(remoteSessionProvider.notifier)
                              .sendSystemAction(
                                active.targetDeviceCode,
                                'ctrl_alt_del',
                              ),
                        ),
                        IconButton(
                          tooltip: 'Ngắt phiên',
                          icon: Icon(
                            Icons.call_end_rounded,
                            size: 18,
                            color: p.crimsonInk,
                          ),
                          onPressed: () => ref
                              .read(remoteSessionProvider.notifier)
                              .disconnectSession(active.targetDeviceCode),
                        ),
                      ],
                    ],
                  ),
                ),
              if (ws.lastError != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  color: p.crimsonDot.withValues(alpha: 0.12),
                  child: Text(
                    ws.lastError!,
                    style: TextStyle(color: p.crimsonInk, fontSize: 12),
                  ),
                ),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: active == null
                          ? Center(
                              child: Text(
                                'Chọn máy trạm bên trái hoặc bấm "Điều khiển máy này" trong cuộc trò chuyện.',
                                style: TextStyle(color: p.inkSecondary),
                              ),
                            )
                          : _RemoteCanvasView(session: active),
                    ),
                    if (active != null && ws.showFileTransfer)
                      RemoteFileTransferPane(
                        targetDeviceCode: active.targetDeviceCode,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _RemoteCanvasView extends HookConsumerWidget {
  const _RemoteCanvasView({required this.session});

  final RemoteSessionTabState session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final decoded = useState<ui.Image?>(null);

    useEffect(() {
      final bytes = session.rgba;
      if (bytes == null || session.width <= 0 || session.height <= 0) {
        return null;
      }
      var cancelled = false;
      ui.decodeImageFromPixels(
        bytes,
        session.width,
        session.height,
        ui.PixelFormat.rgba8888,
        (img) {
          if (cancelled) {
            img.dispose();
            return;
          }
          decoded.value?.dispose();
          decoded.value = img;
        },
      );
      return () {
        cancelled = true;
      };
    }, [session.frameSeq]);

    if (decoded.value == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text(
              session.lastError ??
                  (session.connecting
                      ? 'Đang kết nối E2EE tới ${session.targetDeviceCode}...'
                      : 'Đang chờ khung hình từ ${session.targetDeviceCode}...'),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (_, box) {
        return Listener(
          onPointerDown: (e) {
            final x = (e.localPosition.dx / box.maxWidth * session.width)
                .round();
            final y = (e.localPosition.dy / box.maxHeight * session.height)
                .round();
            ref
                .read(remoteSessionProvider.notifier)
                .sendMouseEvent(
                  targetDeviceCode: session.targetDeviceCode,
                  mask: 1,
                  x: x,
                  y: y,
                );
          },
          onPointerUp: (e) {
            final x = (e.localPosition.dx / box.maxWidth * session.width)
                .round();
            final y = (e.localPosition.dy / box.maxHeight * session.height)
                .round();
            ref
                .read(remoteSessionProvider.notifier)
                .sendMouseEvent(
                  targetDeviceCode: session.targetDeviceCode,
                  mask: 2,
                  x: x,
                  y: y,
                );
          },
          child: Container(
            color: Colors.black,
            child: RawImage(image: decoded.value, fit: BoxFit.contain),
          ),
        );
      },
    );
  }
}

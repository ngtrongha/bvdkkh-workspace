import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/models/staff_user.dart';
import '../../auth/providers/auth_providers.dart';
import '../domain/remote_models.dart';
import '../providers/local_host_provider.dart';
import '../providers/remote_client_prefs_provider.dart';
import '../providers/remote_directory_provider.dart';
import '../providers/remote_session_provider.dart';
import 'incoming_session_panel.dart';
import 'remote_desktop_sidebar.dart';
import 'remote_dialogs.dart';
import 'remote_file_transfer_pane.dart';

class RemoteWorkspaceScreen extends HookConsumerWidget {
  const RemoteWorkspaceScreen({
    super.key,
    this.onRequestLogin,
    this.onOpenSettings,
  });

  final VoidCallback? onRequestLogin;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final ws = ref.watch(remoteSessionProvider);
    final clientPrefs = ref.watch(remoteClientPrefsProvider);
    final clientPrefsCtrl = ref.read(remoteClientPrefsProvider.notifier);
    final hostCtrl = ref.read(localHostProvider.notifier);
    final isAuthenticated = auth.isAuthenticated;
    final canControl = auth.user?.canControlRemoteDevices ?? false;
    final p = context.palette;

    // Periodic host status poll so incoming sessions / temp password stay current.
    useEffect(() {
      final timer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => hostCtrl.refresh(),
      );
      return timer.cancel;
    }, const []);

    useEffect(() {
      if (isAuthenticated && canControl) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          ref.read(remoteDirectoryProvider.notifier).refreshDevices();
        });
      }
      return null;
    }, [isAuthenticated, canControl]);

    final showingHome = useState(true);
    final connectMode = useState('desktop');
    final viewOnlyActive = useState(false);
    final privacyActive = useState(false);
    final quickCtrl = useTextEditingController();

    useEffect(() {
      if (ws.activeTarget != null) {
        showingHome.value = false;
      } else {
        showingHome.value = true;
      }
      return null;
    }, [ws.activeTarget]);

    final active = showingHome.value ? null : ws.activeSession;

    Future<void> openWolDialog([String initialMac = '']) async {
      final res = await showDialog<(String, String)>(
        context: context,
        builder: (_) => WakeOnLanDialog(initialMac: initialMac),
      );
      if (res == null || !context.mounted) return;
      final sent = clientPrefsCtrl.sendWol(
        [res.$1],
        subnet: res.$2.isEmpty ? null : res.$2,
      );
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              sent > 0
                  ? 'Đã gửi gói Wake-on-LAN tới ${res.$1}.'
                  : 'Không thể gửi gói WOL tới ${res.$1}.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }

    Future<void> connectCode(
      String rawCode, {
      String displayName = '',
      String? modeOverride,
    }) async {
      final code = rawCode.trim();
      if (code.isEmpty) return;
      if (!canControl) return;
      final mode = modeOverride ?? connectMode.value;
      final ok = await ref
          .read(remoteSessionProvider.notifier)
          .connectByDeviceCode(code, displayName: displayName, mode: mode);
      if (ok) {
        clientPrefsCtrl.recordRecent(code, hostname: displayName);
        showingHome.value = false;
      }
    }

    return Column(
      children: [
        // Top session tab strip when at least one remote viewer session exists.
        if (ws.sessions.isNotEmpty)
          Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: p.surface,
              border: Border(bottom: BorderSide(color: p.border)),
            ),
            child: Row(
              children: [
                InputChip(
                  selected: showingHome.value,
                  avatar: const Icon(Icons.home_outlined, size: 15),
                  label: const Text('Trang chủ Remote'),
                  onPressed: () => showingHome.value = true,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: ws.sessions.values.map((s) {
                      final isSel =
                          !showingHome.value &&
                          s.targetDeviceCode == ws.activeTarget;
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
                          onPressed: () {
                            ref
                                .read(remoteSessionProvider.notifier)
                                .selectSession(s.targetDeviceCode);
                            showingHome.value = false;
                          },
                          onDeleted: () => ref
                              .read(remoteSessionProvider.notifier)
                              .disconnectSession(s.targetDeviceCode),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),

        // Main Remote body (viewer OR home sidebar + peer directory)
        Expanded(
          child: active != null
              ? _ActiveRemoteViewerPane(
                  session: active,
                  showFileTransfer: ws.showFileTransfer,
                  viewOnly: viewOnlyActive.value,
                  privacyActive: privacyActive.value,
                  viewMode: clientPrefs.viewMode,
                  showHud: clientPrefs.showQualityHud,
                  onToggleViewOnly: () =>
                      viewOnlyActive.value = !viewOnlyActive.value,
                  onTogglePrivacy: () {
                    final next = !privacyActive.value;
                    privacyActive.value = next;
                    ref
                        .read(remoteSessionProvider.notifier)
                        .sendControlPayload(active.targetDeviceCode, {
                          'kind': 'privacy_curtain',
                          'enabled': next,
                        });
                  },
                  onToggleFitMode: () {
                    clientPrefsCtrl.update(
                      viewMode: clientPrefs.viewMode == 'fit'
                          ? 'original'
                          : 'fit',
                    );
                  },
                  onOpenQuality: () {
                    showDialog<void>(
                      context: context,
                      builder: (_) => RemoteQualityDialog(
                        onApply: (nextPrefs) {
                          ref
                              .read(remoteSessionProvider.notifier)
                              .sendControlPayload(active.targetDeviceCode, {
                                'kind': 'quality',
                                'preset': nextPrefs.qualityPreset,
                                'codec': nextPrefs.preferredCodec,
                                'fps': nextPrefs.customFps,
                                'show_cursor': nextPrefs.showRemoteCursor,
                              });
                        },
                      ),
                    );
                  },
                )
              : LayoutBuilder(
                  builder: (_, box) {
                    final sidebarWidth = box.maxWidth >= 1100
                        ? 356.0
                        : math.max(
                            270.0,
                            math.min(356.0, box.maxWidth * 0.36),
                          );
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: sidebarWidth,
                          child: RemoteDesktopSidebar(
                            onOpenSettings: onOpenSettings,
                          ),
                        ),
                        VerticalDivider(width: 1, color: p.border),
                        Expanded(
                          child: Column(
                            children: [
                              Expanded(
                                child: _RemoteDirectoryPane(
                                  isAuthenticated: isAuthenticated,
                                  canControl: canControl,
                                  quickCtrl: quickCtrl,
                                  connectMode: connectMode.value,
                                  lastError: ws.lastError,
                                  onConnectModeChanged: (m) =>
                                      connectMode.value = m,
                                  onConnect: (code, {displayName = '', mode}) =>
                                      connectCode(
                                        code,
                                        displayName: displayName,
                                        modeOverride: mode,
                                      ),
                                  onOpenWol: openWolDialog,
                                  onRequestLogin: onRequestLogin,
                                ),
                              ),
                              const IncomingSessionPanel(),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
        ),
        if (active != null) const IncomingSessionPanel(),
      ],
    );
  }
}

class _RemoteDirectoryPane extends ConsumerWidget {
  const _RemoteDirectoryPane({
    required this.isAuthenticated,
    required this.canControl,
    required this.quickCtrl,
    required this.connectMode,
    required this.lastError,
    required this.onConnectModeChanged,
    required this.onConnect,
    required this.onOpenWol,
    this.onRequestLogin,
  });

  final bool isAuthenticated;
  final bool canControl;
  final TextEditingController quickCtrl;
  final String connectMode;
  final String? lastError;
  final ValueChanged<String> onConnectModeChanged;
  final Future<void> Function(
    String code, {
    String displayName,
    String? mode,
  })
  onConnect;
  final Future<void> Function([String initialMac]) onOpenWol;
  final VoidCallback? onRequestLogin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final dir = ref.watch(remoteDirectoryProvider);
    final prefs = ref.watch(remoteClientPrefsProvider);
    final prefsCtrl = ref.read(remoteClientPrefsProvider.notifier);
    final activeCategory = useMemoizedTabFallback();

    return _DirectoryTabsBody(
      isAuthenticated: isAuthenticated,
      canControl: canControl,
      quickCtrl: quickCtrl,
      connectMode: connectMode,
      lastError: lastError,
      dir: dir,
      prefs: prefs,
      prefsCtrl: prefsCtrl,
      palette: p,
      initialCategory: activeCategory,
      onConnectModeChanged: onConnectModeChanged,
      onConnect: onConnect,
      onOpenWol: onOpenWol,
      onRequestLogin: onRequestLogin,
    );
  }

  int useMemoizedTabFallback() => isAuthenticated && canControl ? 0 : 1;
}

class _DirectoryTabsBody extends HookConsumerWidget {
  const _DirectoryTabsBody({
    required this.isAuthenticated,
    required this.canControl,
    required this.quickCtrl,
    required this.connectMode,
    required this.lastError,
    required this.dir,
    required this.prefs,
    required this.prefsCtrl,
    required this.palette,
    required this.initialCategory,
    required this.onConnectModeChanged,
    required this.onConnect,
    required this.onOpenWol,
    this.onRequestLogin,
  });

  final bool isAuthenticated;
  final bool canControl;
  final TextEditingController quickCtrl;
  final String connectMode;
  final String? lastError;
  final RemoteDirectoryState dir;
  final RemoteClientPrefs prefs;
  final RemoteClientPrefsController prefsCtrl;
  final HospitalPalette palette;
  final int initialCategory;
  final ValueChanged<String> onConnectModeChanged;
  final Future<void> Function(
    String code, {
    String displayName,
    String? mode,
  })
  onConnect;
  final Future<void> Function([String initialMac]) onOpenWol;
  final VoidCallback? onRequestLogin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final category = useState(initialCategory);

    return ColoredBox(
      color: palette.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Quick-connect header bar
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: palette.surface,
              border: Border(bottom: BorderSide(color: palette.border)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.desktop_windows_rounded,
                          size: 18,
                          color: palette.primary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Điều khiển máy trạm từ xa',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: palette.inkPrimary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: prefs.isScanningLan
                          ? null
                          : () {
                              category.value = 1;
                              prefsCtrl.scanLanPeers();
                            },
                      icon: prefs.isScanningLan
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.wifi_find_outlined, size: 16),
                      label: Text(
                        prefs.isScanningLan ? 'Đang quét LAN...' : 'Quét LAN',
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => onOpenWol(),
                      icon: const Icon(
                        Icons.power_settings_new_rounded,
                        size: 16,
                      ),
                      label: const Text('Bật máy (WOL)'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Fail-closed banners OR outbound quick connect
                if (!isAuthenticated)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: palette.surfaceSubtle,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: palette.border),
                    ),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.lock_outline,
                              size: 17,
                              color: palette.inkSecondary,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'Đăng nhập tài khoản CNTT (quyền devices:control) để điều khiển máy trạm qua máy chủ LAN.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.inkSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (onRequestLogin != null)
                          FilledButton.icon(
                            onPressed: onRequestLogin,
                            icon: const Icon(Icons.login_rounded, size: 16),
                            label: const Text('Đăng nhập'),
                          ),
                      ],
                    ),
                  )
                else if (!canControl)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: palette.crimsonSoft,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: palette.crimsonBorder),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.gpp_maybe_outlined,
                          size: 18,
                          color: palette.crimsonInk,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Tài khoản của bạn chưa được cấp quyền điều khiển máy trạm từ xa (devices:control).',
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.crimsonInk,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 260,
                        child: TextField(
                          controller: quickCtrl,
                          decoration: const InputDecoration(
                            isDense: true,
                            hintText: 'Nhập mã máy (device_code)',
                            prefixIcon: Icon(Icons.dialpad_outlined, size: 17),
                          ),
                          onSubmitted: (v) => onConnect(v),
                        ),
                      ),
                      DropdownButton<String>(
                        value: connectMode,
                        underline: const SizedBox.shrink(),
                        items: const [
                          DropdownMenuItem(
                            value: 'desktop',
                            child: Text('Điều khiển'),
                          ),
                          DropdownMenuItem(
                            value: 'view_only',
                            child: Text('Chỉ xem'),
                          ),
                          DropdownMenuItem(
                            value: 'file_transfer',
                            child: Text('Truyền tệp'),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) onConnectModeChanged(v);
                        },
                      ),
                      FilledButton.icon(
                        onPressed: () => onConnect(quickCtrl.text),
                        icon: const Icon(Icons.play_arrow_rounded, size: 18),
                        label: const Text('Kết nối'),
                      ),
                      IconButton(
                        tooltip: 'Làm mới danh sách thiết bị',
                        icon: const Icon(Icons.refresh, size: 18),
                        onPressed: () => ref
                            .read(remoteDirectoryProvider.notifier)
                            .refreshDevices(),
                      ),
                    ],
                  ),
                if (lastError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    lastError!,
                    style: TextStyle(fontSize: 12, color: palette.crimsonInk),
                  ),
                ],
                const SizedBox(height: 10),

                // Directory category chips + search / view toggle
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (canControl)
                          ChoiceChip(
                            label: Text('Máy trạm (${dir.devices.length})'),
                            selected: category.value == 0,
                            onSelected: (_) => category.value = 0,
                          ),
                        ChoiceChip(
                          label: Text('Đã quét LAN (${prefs.lanPeers.length})'),
                          selected: category.value == 1,
                          onSelected: (_) => category.value = 1,
                        ),
                        ChoiceChip(
                          label: Text(
                            'Yêu thích (${prefs.favoriteCodes.length})',
                          ),
                          selected: category.value == 2,
                          onSelected: (_) => category.value = 2,
                        ),
                        ChoiceChip(
                          label: Text('Gần đây (${prefs.recentPeers.length})'),
                          selected: category.value == 3,
                          onSelected: (_) => category.value = 3,
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (category.value == 0 && canControl) ...[
                          FilterChip(
                            label: const Text('Chỉ Online'),
                            selected: dir.onlineOnly,
                            onSelected: (v) => ref
                                .read(remoteDirectoryProvider.notifier)
                                .setOnlineOnly(v),
                          ),
                          const SizedBox(width: 6),
                        ],
                        IconButton(
                          tooltip: prefs.gridView
                              ? 'Chuyển sang dạng danh sách'
                              : 'Chuyển sang dạng lưới',
                          icon: Icon(
                            prefs.gridView
                                ? Icons.view_list_outlined
                                : Icons.grid_view_outlined,
                            size: 18,
                          ),
                          onPressed: () =>
                              prefsCtrl.update(gridView: !prefs.gridView),
                        ),
                      ],
                    ),
                  ],
                ),
                if (category.value == 0 && canControl) ...[
                  const SizedBox(height: 8),
                  TextField(
                    decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search, size: 18),
                      hintText: 'Lọc theo tên máy, khoa/phòng, IP hoặc mã thiết bị',
                    ),
                    onChanged: (v) =>
                        ref.read(remoteDirectoryProvider.notifier).setQuery(v),
                  ),
                ],
              ],
            ),
          ),

          // Directory listing area
          Expanded(
            child: _buildCategoryContent(context, ref, category.value),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryContent(
    BuildContext context,
    WidgetRef ref,
    int category,
  ) {
    if (category == 1) {
      if (prefs.lanPeers.isEmpty) {
        return Center(
          child: Text(
            'Chưa phát hiện thiết bị LAN. Nhấn "Quét LAN" để dò máy trạm cùng mạng nội bộ.',
            style: TextStyle(color: palette.inkSecondary, fontSize: 13),
          ),
        );
      }
      return ListView.separated(
        padding: const EdgeInsets.all(14),
        itemCount: prefs.lanPeers.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (_, idx) {
          final peer = prefs.lanPeers[idx];
          return Card(
            child: ListTile(
              leading: Icon(Icons.lan_outlined, color: palette.primary),
              title: Text(
                peer.hostname.isNotEmpty ? peer.hostname : peer.deviceCode,
              ),
              subtitle: Text(
                '${peer.deviceCode} · ${peer.ipAddress} ${peer.osVersion}',
              ),
              trailing: canControl
                  ? FilledButton.tonal(
                      onPressed: () => onConnect(
                        peer.deviceCode,
                        displayName: peer.hostname,
                      ),
                      child: const Text('Kết nối'),
                    )
                  : null,
            ),
          );
        },
      );
    }

    if (category == 2) {
      final favDevices = dir.devices
          .where((d) => prefs.favoriteCodes.contains(d.deviceCode))
          .toList();
      final missingCodes = prefs.favoriteCodes
          .where((c) => !favDevices.any((d) => d.deviceCode == c))
          .toList();
      if (favDevices.isEmpty && missingCodes.isEmpty) {
        return Center(
          child: Text(
            'Chưa có thiết bị yêu thích. Nhấn biểu tượng ★ trên máy trạm để ghim.',
            style: TextStyle(color: palette.inkSecondary, fontSize: 13),
          ),
        );
      }
      return ListView(
        padding: const EdgeInsets.all(14),
        children: [
          for (final d in favDevices)
            _ManagedDeviceRow(
              device: d,
              isFav: true,
              canControl: canControl,
              onToggleFav: () => prefsCtrl.toggleFavorite(d.deviceCode),
              onConnect: (mode) => onConnect(
                d.deviceCode,
                displayName: d.hostname,
                mode: mode,
              ),
              onWol: () => onOpenWol(),
            ),
          for (final code in missingCodes)
            Card(
              child: ListTile(
                leading: const Icon(Icons.star_rounded, color: Colors.amber),
                title: Text(formatDeviceCode(code)),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, size: 18),
                  onPressed: () => prefsCtrl.toggleFavorite(code),
                ),
              ),
            ),
        ],
      );
    }

    if (category == 3) {
      if (prefs.recentPeers.isEmpty) {
        return Center(
          child: Text(
            'Chưa có phiên điều khiển gần đây.',
            style: TextStyle(color: palette.inkSecondary, fontSize: 13),
          ),
        );
      }
      return ListView.separated(
        padding: const EdgeInsets.all(14),
        itemCount: prefs.recentPeers.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (_, idx) {
          final rp = prefs.recentPeers[idx];
          return Card(
            child: ListTile(
              leading: Icon(Icons.history_rounded, color: palette.inkSecondary),
              title: Text(
                rp.hostname.isNotEmpty
                    ? rp.hostname
                    : formatDeviceCode(rp.deviceCode),
              ),
              subtitle: Text(
                '${formatDeviceCode(rp.deviceCode)}${rp.ipAddress.isNotEmpty ? ' · ${rp.ipAddress}' : ''}',
              ),
              trailing: canControl
                  ? FilledButton.tonal(
                      onPressed: () => onConnect(
                        rp.deviceCode,
                        displayName: rp.hostname,
                      ),
                      child: const Text('Kết nối lại'),
                    )
                  : null,
            ),
          );
        },
      );
    }

    // Category 0: Managed Hospital Devices (server-brokered, requires devices:control)
    if (!canControl) {
      return Center(
        child: Text(
          'Cần đăng nhập tài khoản có quyền devices:control để xem danh sách máy trạm quản lý.',
          style: TextStyle(color: palette.inkSecondary, fontSize: 13),
          textAlign: TextAlign.center,
        ),
      );
    }
    if (dir.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (dir.filtered.isEmpty) {
      return Center(
        child: Text(
          'Không tìm thấy máy trạm phù hợp.',
          style: TextStyle(color: palette.inkSecondary, fontSize: 13),
        ),
      );
    }

    if (prefs.gridView) {
      return GridView.builder(
        padding: const EdgeInsets.all(14),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 300,
          mainAxisExtent: 146,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
        ),
        itemCount: dir.filtered.length,
        itemBuilder: (_, idx) {
          final d = dir.filtered[idx];
          final isFav = prefs.favoriteCodes.contains(d.deviceCode);
          return _ManagedDeviceCard(
            device: d,
            isFav: isFav,
            onToggleFav: () => prefsCtrl.toggleFavorite(d.deviceCode),
            onConnect: (mode) => onConnect(
              d.deviceCode,
              displayName: d.hostname,
              mode: mode,
            ),
            onWol: () => onOpenWol(),
          );
        },
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: dir.filtered.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, idx) {
        final d = dir.filtered[idx];
        return _ManagedDeviceRow(
          device: d,
          isFav: prefs.favoriteCodes.contains(d.deviceCode),
          canControl: canControl,
          onToggleFav: () => prefsCtrl.toggleFavorite(d.deviceCode),
          onConnect: (mode) => onConnect(
            d.deviceCode,
            displayName: d.hostname,
            mode: mode,
          ),
          onWol: () => onOpenWol(),
        );
      },
    );
  }
}

class _ManagedDeviceCard extends StatelessWidget {
  const _ManagedDeviceCard({
    required this.device,
    required this.isFav,
    required this.onToggleFav,
    required this.onConnect,
    required this.onWol,
  });

  final ManagedDeviceItem device;
  final bool isFav;
  final VoidCallback onToggleFav;
  final ValueChanged<String> onConnect;
  final VoidCallback onWol;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.desktop_windows_outlined,
                  size: 18,
                  color: device.isOnline ? AppTheme.leafGreen : p.inkMuted,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    device.hostname.isNotEmpty
                        ? device.hostname
                        : device.deviceCode,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ),
                if (device.isVip)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: p.crimsonSoft,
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
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 26,
                    minHeight: 26,
                  ),
                  icon: Icon(
                    isFav ? Icons.star_rounded : Icons.star_outline_rounded,
                    size: 17,
                    color: isFav ? Colors.amber : p.inkMuted,
                  ),
                  onPressed: onToggleFav,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              formatDeviceCode(device.deviceCode),
              style: AppTheme.tabular(
                TextStyle(fontSize: 12, color: p.primary),
              ),
            ),
            Text(
              '${device.ipAddress}${device.note.isNotEmpty ? ' · ${device.note}' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: p.inkSecondary),
            ),
            const Spacer(),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      minimumSize: Size.zero,
                    ),
                    onPressed: () => onConnect('desktop'),
                    child: const Text(
                      'Điều khiển',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Truyền tệp',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.folder_copy_outlined, size: 17),
                  onPressed: () => onConnect('file_transfer'),
                ),
                IconButton(
                  tooltip: 'Bật máy (WOL)',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.power_settings_new_rounded, size: 17),
                  onPressed: onWol,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ManagedDeviceRow extends StatelessWidget {
  const _ManagedDeviceRow({
    required this.device,
    required this.isFav,
    required this.canControl,
    required this.onToggleFav,
    required this.onConnect,
    required this.onWol,
  });

  final ManagedDeviceItem device;
  final bool isFav;
  final bool canControl;
  final VoidCallback onToggleFav;
  final ValueChanged<String> onConnect;
  final VoidCallback onWol;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: Icon(
          Icons.desktop_windows_outlined,
          color: device.isOnline ? AppTheme.leafGreen : p.inkMuted,
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(
                device.hostname.isNotEmpty
                    ? device.hostname
                    : device.deviceCode,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (device.isVip)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: p.crimsonSoft,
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
          '${formatDeviceCode(device.deviceCode)} · ${device.ipAddress}${device.note.isNotEmpty ? ' · ${device.note}' : ''}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Wrap(
          spacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            IconButton(
              icon: Icon(
                isFav ? Icons.star_rounded : Icons.star_outline_rounded,
                size: 18,
                color: isFav ? Colors.amber : p.inkMuted,
              ),
              onPressed: onToggleFav,
            ),
            if (canControl) ...[
              FilledButton.tonal(
                onPressed: () => onConnect('desktop'),
                child: const Text('Kết nối'),
              ),
              IconButton(
                tooltip: 'Truyền tệp',
                icon: const Icon(Icons.folder_copy_outlined, size: 18),
                onPressed: () => onConnect('file_transfer'),
              ),
            ],
            IconButton(
              tooltip: 'Bật máy (WOL)',
              icon: const Icon(Icons.power_settings_new_rounded, size: 18),
              onPressed: onWol,
            ),
          ],
        ),
      ),
    );
  }
}

class _ActiveRemoteViewerPane extends ConsumerWidget {
  const _ActiveRemoteViewerPane({
    required this.session,
    required this.showFileTransfer,
    required this.viewOnly,
    required this.privacyActive,
    required this.viewMode,
    required this.showHud,
    required this.onToggleViewOnly,
    required this.onTogglePrivacy,
    required this.onToggleFitMode,
    required this.onOpenQuality,
  });

  final RemoteSessionTabState session;
  final bool showFileTransfer;
  final bool viewOnly;
  final bool privacyActive;
  final String viewMode;
  final bool showHud;
  final VoidCallback onToggleViewOnly;
  final VoidCallback onTogglePrivacy;
  final VoidCallback onToggleFitMode;
  final VoidCallback onOpenQuality;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final ctrl = ref.read(remoteSessionProvider.notifier);

    return Column(
      children: [
        // Viewer toolbar
        Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: p.surfaceSubtle,
            border: Border(bottom: BorderSide(color: p.border)),
          ),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      FilterChip(
                        visualDensity: VisualDensity.compact,
                        label: const Text('Chỉ xem'),
                        selected: viewOnly,
                        onSelected: (_) => onToggleViewOnly(),
                      ),
                      const SizedBox(width: 6),
                      FilterChip(
                        visualDensity: VisualDensity.compact,
                        label: const Text('Màn hình riêng tư'),
                        selected: privacyActive,
                        onSelected: (_) => onTogglePrivacy(),
                      ),
                      const SizedBox(width: 6),
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(
                          viewMode == 'fit'
                              ? Icons.fit_screen_outlined
                              : Icons.crop_original_outlined,
                          size: 15,
                        ),
                        label: Text(
                          viewMode == 'fit' ? 'Vừa khung' : 'Tỷ lệ 1:1',
                        ),
                        onPressed: onToggleFitMode,
                      ),
                      const SizedBox(width: 6),
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.tune_outlined, size: 15),
                        label: const Text('Chất lượng'),
                        onPressed: onOpenQuality,
                      ),
                      if (showHud && session.width > 0) ...[
                        const SizedBox(width: 10),
                        Text(
                          '${session.width}x${session.height} · ${session.fps.toStringAsFixed(0)} FPS · ${session.rttMs} ms · ${(session.activeCodec ?? 'auto').toUpperCase()}',
                          style: AppTheme.tabular(
                            TextStyle(fontSize: 11, color: p.inkSecondary),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: session.audioMuted ? 'Bật âm thanh' : 'Tắt âm thanh',
                icon: Icon(
                  session.audioMuted
                      ? Icons.volume_off_outlined
                      : Icons.volume_up_outlined,
                  size: 18,
                ),
                onPressed: () => ctrl.toggleMute(session.targetDeviceCode),
              ),
              IconButton(
                tooltip: 'Truyền tệp tin',
                icon: const Icon(Icons.folder_copy_outlined, size: 18),
                onPressed: ctrl.toggleFileTransfer,
              ),
              PopupMenuButton<String>(
                tooltip: 'Thao tác hệ thống',
                icon: const Icon(Icons.keyboard_outlined, size: 18),
                onSelected: (action) =>
                    ctrl.sendSystemAction(session.targetDeviceCode, action),
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'ctrl_alt_del',
                    child: Text('Gửi Ctrl+Alt+Del'),
                  ),
                  PopupMenuItem(
                    value: 'lock_screen',
                    child: Text('Khóa màn hình máy đích'),
                  ),
                  PopupMenuItem(
                    value: 'restart',
                    child: Text('Khởi động lại máy đích'),
                  ),
                ],
              ),
              IconButton(
                tooltip: 'Ngắt phiên',
                icon: Icon(
                  Icons.call_end_rounded,
                  size: 18,
                  color: p.crimsonInk,
                ),
                onPressed: () =>
                    ctrl.disconnectSession(session.targetDeviceCode),
              ),
            ],
          ),
        ),
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: _RemoteCanvasView(
                  session: session,
                  viewOnly: viewOnly,
                  viewMode: viewMode,
                ),
              ),
              if (showFileTransfer)
                RemoteFileTransferPane(
                  targetDeviceCode: session.targetDeviceCode,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _RemoteCanvasView extends HookConsumerWidget {
  const _RemoteCanvasView({
    required this.session,
    required this.viewOnly,
    required this.viewMode,
  });

  final RemoteSessionTabState session;
  final bool viewOnly;
  final String viewMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final decoded = useState<ui.Image?>(null);
    final focusNode = useFocusNode();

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
      return ColoredBox(
        color: Colors.black,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(color: Colors.white),
              const SizedBox(height: 12),
              Text(
                session.lastError ??
                    (session.connecting
                        ? 'Đang kết nối E2EE tới ${session.targetDeviceCode}...'
                        : 'Đang chờ khung hình từ ${session.targetDeviceCode}...'),
                style: const TextStyle(color: Colors.white70),
              ),
            ],
          ),
        ),
      );
    }

    final ctrl = ref.read(remoteSessionProvider.notifier);

    return KeyboardListener(
      focusNode: focusNode,
      onKeyEvent: (ev) {
        if (viewOnly) return;
        final isDown = ev is KeyDownEvent || ev is KeyRepeatEvent;
        if (!isDown && ev is! KeyUpEvent) return;
        final kb = HardwareKeyboard.instance;
        final mods = <String>[
          if (kb.isControlPressed) 'ctrl',
          if (kb.isAltPressed) 'alt',
          if (kb.isShiftPressed) 'shift',
          if (kb.isMetaPressed) 'meta',
        ];
        ctrl.sendKeyEvent(
          targetDeviceCode: session.targetDeviceCode,
          key: ev.logicalKey.keyLabel.isNotEmpty
              ? ev.logicalKey.keyLabel
              : ev.logicalKey.debugName ?? '',
          down: isDown,
          modifiers: mods,
        );
      },
      child: LayoutBuilder(
        builder: (_, box) {
          int mapX(double dx) => viewMode == 'original'
              ? dx.round().clamp(0, session.width)
              : (dx / math.max(1.0, box.maxWidth) * session.width)
                    .round()
                    .clamp(0, session.width);
          int mapY(double dy) => viewMode == 'original'
              ? dy.round().clamp(0, session.height)
              : (dy / math.max(1.0, box.maxHeight) * session.height)
                    .round()
                    .clamp(0, session.height);

          final image = RawImage(
            image: decoded.value,
            width: viewMode == 'original' ? session.width.toDouble() : null,
            height: viewMode == 'original' ? session.height.toDouble() : null,
            fit: viewMode == 'original' ? BoxFit.none : BoxFit.contain,
          );

          final interactive = Listener(
            onPointerDown: (e) {
              focusNode.requestFocus();
              if (viewOnly) return;
              final mask = (e.buttons & kSecondaryMouseButton) != 0
                  ? 4
                  : ((e.buttons & kMiddleMouseButton) != 0 ? 16 : 1);
              ctrl.sendMouseEvent(
                targetDeviceCode: session.targetDeviceCode,
                mask: mask,
                x: mapX(e.localPosition.dx),
                y: mapY(e.localPosition.dy),
              );
            },
            onPointerUp: (e) {
              if (viewOnly) return;
              ctrl.sendMouseEvent(
                targetDeviceCode: session.targetDeviceCode,
                mask: 2,
                x: mapX(e.localPosition.dx),
                y: mapY(e.localPosition.dy),
              );
            },
            onPointerHover: (e) {
              if (viewOnly) return;
              ctrl.sendMouseEvent(
                targetDeviceCode: session.targetDeviceCode,
                mask: 0,
                x: mapX(e.localPosition.dx),
                y: mapY(e.localPosition.dy),
              );
            },
            child: image,
          );

          if (viewMode == 'original') {
            return ColoredBox(
              color: Colors.black,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SingleChildScrollView(child: interactive),
              ),
            );
          }

          return ColoredBox(color: Colors.black, child: interactive);
        },
      ),
    );
  }
}

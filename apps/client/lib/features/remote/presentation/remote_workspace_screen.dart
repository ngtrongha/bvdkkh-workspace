import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/hospital_brand_widgets.dart';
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
import 'remote_stitch_colors.dart';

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
    final hostStatus = ref.watch(localHostProvider);
    final clientPrefs = ref.watch(remoteClientPrefsProvider);
    final clientPrefsCtrl = ref.read(remoteClientPrefsProvider.notifier);
    final hostCtrl = ref.read(localHostProvider.notifier);
    final isAuthenticated = auth.isAuthenticated;
    final canControl = auth.user?.canControlRemoteDevices ?? false;
    final hairline = RemoteStitchColors.hairlineOf(context);
    final canvas = RemoteStitchColors.canvasOf(context);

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
      if (code.isEmpty || !canControl) return;
      final mode = modeOverride ?? connectMode.value;
      final ok = await ref
          .read(remoteSessionProvider.notifier)
          .connectByDeviceCode(code, displayName: displayName, mode: mode);
      if (ok) {
        clientPrefsCtrl.recordRecent(code, hostname: displayName);
        showingHome.value = false;
      }
    }

    return ColoredBox(
      color: canvas,
      child: Column(
        children: [
          // Stitch 48px institutional header bar
          _StitchHeaderBar(
            hostReady: hostStatus.isServiceActive,
            user: auth.user,
            onRequestLogin: onRequestLogin,
            onOpenSettings: onOpenSettings,
          ),

          // Top session tab strip when at least one viewer session exists.
          if (ws.sessions.isNotEmpty)
            Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: RemoteStitchColors.surfaceOf(context),
                border: Border(bottom: BorderSide(color: hairline)),
              ),
              child: Row(
                children: [
                  InputChip(
                    selected: showingHome.value,
                    selectedColor: RemoteStitchColors.clinicalTeal.withValues(
                      alpha: 0.16,
                    ),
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
                            selectedColor: RemoteStitchColors.clinicalTeal
                                .withValues(alpha: 0.16),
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

          // Main Remote body (viewer OR Stitch home sidebar + 2-card directory)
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
                      final sidebarWidth = box.maxWidth >= 1000
                          ? 380.0
                          : math.max(
                              260.0,
                              math.min(380.0, box.maxWidth * 0.40),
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
                          VerticalDivider(width: 1, color: hairline),
                          Expanded(
                            child: Column(
                              children: [
                                Expanded(
                                  child: _StitchDirectoryCards(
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

          // Stitch 28px footer bar
          _StitchFooterBar(
            hostReady: hostStatus.isServiceActive,
            version: hostStatus.version.isNotEmpty
                ? hostStatus.version
                : '1.0.0',
          ),
        ],
      ),
    );
  }
}

class _StitchHeaderBar extends StatelessWidget {
  const _StitchHeaderBar({
    required this.hostReady,
    required this.user,
    this.onRequestLogin,
    this.onOpenSettings,
  });

  final bool hostReady;
  final StaffUser? user;
  final VoidCallback? onRequestLogin;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final isDark = RemoteStitchColors.isDark(context);
    final headerBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final pillBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9);
    final hairline = RemoteStitchColors.hairlineOf(context);
    final textPrimary = RemoteStitchColors.textPrimaryOf(context);
    final textSecondary = RemoteStitchColors.textSecondaryOf(context);
    final statusColor = hostReady
        ? RemoteStitchColors.statusGreen
        : RemoteStitchColors.statusRed;
    final statusText = hostReady ? 'Sẵn sàng' : 'Chưa kết nối';
    final compact = MediaQuery.sizeOf(context).width < 960;

    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: headerBg,
        border: Border(bottom: BorderSide(color: hairline)),
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(
                color: RemoteStitchColors.clinicalTeal.withValues(alpha: 0.35),
                width: 1.5,
              ),
            ),
            padding: const EdgeInsets.all(2),
            child: const ClipOval(child: HospitalAppLogo(size: 28, radius: 14)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        'BVĐK KHÁNH HÒA',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: textPrimary,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                    if (!compact) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: RemoteStitchColors.clinicalTeal.withValues(
                            alpha: 0.14,
                          ),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text(
                          'BVDKKH WORKSPACE',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            color: RemoteStitchColors.clinicalTeal,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (!compact)
                  Text(
                    'HỆ THỐNG ĐIỀU HÀNH HỖ TRỢ IT & Y TẾ TỪ XA',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w500,
                      color: textSecondary,
                      letterSpacing: 0.3,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),

          // Server status pill
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: pillBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: hairline),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: statusColor,
                  ),
                ),
                const SizedBox(width: 6),
                if (!compact)
                  Text(
                    'Máy chủ: ',
                    style: TextStyle(fontSize: 11, color: textSecondary),
                  ),
                Text(
                  statusText,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: statusColor,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),

          // Auth chip
          InkWell(
            key: const Key('header-auth-button'),
            borderRadius: BorderRadius.circular(6),
            onTap: user == null ? onRequestLogin : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: user == null
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.account_circle_outlined,
                          size: 18,
                          color: textSecondary,
                        ),
                        if (!compact) ...[
                          const SizedBox(width: 5),
                          Text(
                            'Chưa đăng nhập',
                            style: TextStyle(
                              fontSize: 11,
                              color: textSecondary,
                            ),
                          ),
                        ],
                      ],
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircleAvatar(
                          radius: 12,
                          backgroundColor: RemoteStitchColors.clinicalTeal
                              .withValues(alpha: 0.15),
                          child: Text(
                            user!.fullName.isNotEmpty
                                ? user!.fullName.substring(0, 1).toUpperCase()
                                : 'U',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: RemoteStitchColors.clinicalTeal,
                            ),
                          ),
                        ),
                        if (!compact) ...[
                          const SizedBox(width: 6),
                          Text(
                            user!.employeeCode,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: textPrimary,
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
          ),
          if (onOpenSettings != null) ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Cài đặt Remote',
              icon: Icon(
                Icons.settings_outlined,
                size: 19,
                color: textSecondary,
              ),
              onPressed: onOpenSettings,
            ),
          ],
        ],
      ),
    );
  }
}

class _StitchFooterBar extends StatelessWidget {
  const _StitchFooterBar({required this.hostReady, required this.version});

  final bool hostReady;
  final String version;

  @override
  Widget build(BuildContext context) {
    final hairline = RemoteStitchColors.hairlineOf(context);
    final surface = RemoteStitchColors.surfaceOf(context);
    final textSecondary = RemoteStitchColors.textSecondaryOf(context);
    final dotColor = hostReady
        ? RemoteStitchColors.statusGreen
        : RemoteStitchColors.statusRed;

    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: surface,
        border: Border(top: BorderSide(color: hairline)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'BVDKKH Workspace v$version · Mạng nội bộ LAN (Air-Gapped)',
                style: TextStyle(fontSize: 11, color: textSecondary),
              ),
            ],
          ),
          Text(
            'F8: Báo sự cố IT · Ctrl+,: Cài đặt',
            style: TextStyle(fontSize: 11, color: textSecondary),
          ),
        ],
      ),
    );
  }
}

class _StitchDirectoryCards extends HookConsumerWidget {
  const _StitchDirectoryCards({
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
    final dir = ref.watch(remoteDirectoryProvider);
    final prefs = ref.watch(remoteClientPrefsProvider);
    final prefsCtrl = ref.read(remoteClientPrefsProvider.notifier);
    final category = useState(isAuthenticated && canControl ? 0 : 1);

    final isDark = RemoteStitchColors.isDark(context);
    final hairline = RemoteStitchColors.hairlineOf(context);
    final surface = RemoteStitchColors.surfaceOf(context);
    final cardBg = RemoteStitchColors.cardOf(context);
    final cardHeaderBg = isDark
        ? const Color(0xFF0F172A)
        : const Color(0xFFF1F5F9);
    final textPrimary = RemoteStitchColors.textPrimaryOf(context);
    final textSecondary = RemoteStitchColors.textSecondaryOf(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Card 1: KẾT NỐI ĐẾN MÁY TRẠM KHÁC / REMOTE CONNECTION
          Container(
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: hairline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: cardHeaderBg,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(11),
                    ),
                    border: Border(bottom: BorderSide(color: hairline)),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.screen_share_rounded,
                        size: 18,
                        color: RemoteStitchColors.clinicalTeal,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'KẾT NỐI ĐẾN MÁY TRẠM KHÁC / REMOTE CONNECTION',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: textPrimary,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ),
                      if (canControl)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: RemoteStitchColors.clinicalTeal.withValues(
                              alpha: isDark ? 0.16 : 0.1,
                            ),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: RemoteStitchColors.clinicalTeal.withValues(
                                alpha: 0.45,
                              ),
                            ),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.verified_user_outlined,
                                size: 13,
                                color: RemoteStitchColors.clinicalTeal,
                              ),
                              SizedBox(width: 4),
                              Text(
                                'Kỹ thuật viên · Kết nối trực tiếp',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: RemoteStitchColors.clinicalTeal,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'NHẬP MÃ ĐỊNH DANH (PARTNER ID) HOẶC IP NỘI BỘ (VD: 172.16.3.28)',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: textSecondary,
                          letterSpacing: 0.3,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (!isAuthenticated)
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: hairline),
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
                                    size: 16,
                                    color: textSecondary,
                                  ),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      'Đăng nhập tài khoản CNTT (quyền devices:control) để điều khiển máy trạm qua máy chủ LAN.',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: textSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              Wrap(
                                spacing: 8,
                                children: [
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: textPrimary,
                                      side: BorderSide(color: hairline),
                                    ),
                                    onPressed: () => onOpenWol(),
                                    icon: const Icon(
                                      Icons.power_settings_new_outlined,
                                      size: 16,
                                      color: RemoteStitchColors.clinicalTeal,
                                    ),
                                    label: const Text('Bật máy (WOL)'),
                                  ),
                                  if (onRequestLogin != null)
                                    FilledButton.icon(
                                      style: FilledButton.styleFrom(
                                        backgroundColor:
                                            RemoteStitchColors.clinicalTeal,
                                        foregroundColor: Colors.white,
                                      ),
                                      onPressed: onRequestLogin,
                                      icon: const Icon(
                                        Icons.login_rounded,
                                        size: 16,
                                      ),
                                      label: const Text('Đăng nhập'),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        )
                      else if (!canControl)
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: RemoteStitchColors.emergencyRed.withValues(
                              alpha: 0.08,
                            ),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: RemoteStitchColors.emergencyRed.withValues(
                                alpha: 0.3,
                              ),
                            ),
                          ),
                          child: const Row(
                            children: [
                              Icon(
                                Icons.gpp_maybe_outlined,
                                size: 18,
                                color: RemoteStitchColors.emergencyRed,
                              ),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Tài khoản của bạn chưa được cấp quyền điều khiển máy trạm từ xa (devices:control).',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: RemoteStitchColors.emergencyRed,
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
                              width: 264,
                              height: RemoteStitchColors.controlHeight,
                              child: TextField(
                                controller: quickCtrl,
                                maxLines: 1,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                                decoration: InputDecoration(
                                  prefixIcon: const Icon(
                                    Icons.dialpad_outlined,
                                    size: 18,
                                    color: RemoteStitchColors.clinicalTeal,
                                  ),
                                  hintText: 'Nhập mã máy (device_code)',
                                  isDense: true,
                                  filled: true,
                                  fillColor: cardBg,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(
                                      RemoteStitchColors.controlRadius,
                                    ),
                                    borderSide: BorderSide(color: hairline),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(
                                      RemoteStitchColors.controlRadius,
                                    ),
                                    borderSide: BorderSide(color: hairline),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(
                                      RemoteStitchColors.controlRadius,
                                    ),
                                    borderSide: const BorderSide(
                                      color: RemoteStitchColors.clinicalTeal,
                                    ),
                                  ),
                                ),
                                onSubmitted: (v) => onConnect(v),
                              ),
                            ),
                            OutlinedButton.icon(
                              key: const Key('quick-wol-button'),
                              style: OutlinedButton.styleFrom(
                                fixedSize: const Size.fromHeight(
                                  RemoteStitchColors.controlHeight,
                                ),
                                foregroundColor: textPrimary,
                                backgroundColor: cardBg,
                                side: BorderSide(color: hairline),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    RemoteStitchColors.controlRadius,
                                  ),
                                ),
                              ),
                              onPressed: () => onOpenWol(),
                              icon: const Icon(
                                Icons.power_settings_new_outlined,
                                size: 16,
                                color: RemoteStitchColors.clinicalTeal,
                              ),
                              label: const Text('Bật máy (WOL)'),
                            ),
                            OutlinedButton.icon(
                              key: const Key('connect-file-transfer-button'),
                              style: OutlinedButton.styleFrom(
                                fixedSize: const Size.fromHeight(
                                  RemoteStitchColors.controlHeight,
                                ),
                                foregroundColor: textPrimary,
                                backgroundColor: cardBg,
                                side: BorderSide(color: hairline),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    RemoteStitchColors.controlRadius,
                                  ),
                                ),
                              ),
                              onPressed: () => onConnect(
                                quickCtrl.text,
                                mode: 'file_transfer',
                              ),
                              icon: const Icon(Icons.folder_outlined, size: 16),
                              label: const Text('Truyền tệp'),
                            ),
                            FilledButton.icon(
                              key: const Key('connect-desktop-button'),
                              style: FilledButton.styleFrom(
                                fixedSize: const Size.fromHeight(
                                  RemoteStitchColors.controlHeight,
                                ),
                                backgroundColor:
                                    RemoteStitchColors.clinicalTeal,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    RemoteStitchColors.controlRadius,
                                  ),
                                ),
                              ),
                              onPressed: () => onConnect(quickCtrl.text),
                              icon: const Icon(
                                Icons.play_arrow_rounded,
                                size: 18,
                              ),
                              label: const Text('Bắt đầu kết nối'),
                            ),
                          ],
                        ),
                      if (lastError != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          lastError!,
                          style: const TextStyle(
                            fontSize: 12,
                            color: RemoteStitchColors.emergencyRed,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Card 2: DANH SÁCH MÁY TRẠM & PHIÊN LÀM VIỆC / WORKSTATION DIRECTORY
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: cardHeaderBg,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(11),
                      ),
                      border: Border(bottom: BorderSide(color: hairline)),
                    ),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.lan_rounded,
                              size: 18,
                              color: RemoteStitchColors.clinicalTeal,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'DANH SÁCH MÁY TRẠM & PHIÊN LÀM VIỆC / WORKSTATION DIRECTORY',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: textPrimary,
                                  letterSpacing: 0.2,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor:
                                    RemoteStitchColors.clinicalTeal,
                                side: BorderSide(
                                  color: RemoteStitchColors.clinicalTeal
                                      .withValues(alpha: 0.45),
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: prefs.isScanningLan
                                  ? null
                                  : () {
                                      category.value = 1;
                                      prefsCtrl.scanLanPeers();
                                    },
                              icon: prefs.isScanningLan
                                  ? const SizedBox(
                                      width: 13,
                                      height: 13,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: RemoteStitchColors.clinicalTeal,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.wifi_find_outlined,
                                      size: 15,
                                    ),
                              label: Text(
                                prefs.isScanningLan
                                    ? 'Đang quét...'
                                    : 'Quét LAN',
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                            if (canControl)
                              IconButton(
                                tooltip: 'Làm mới danh sách',
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.refresh, size: 17),
                                onPressed: () => ref
                                    .read(remoteDirectoryProvider.notifier)
                                    .refreshDevices(),
                              ),
                            IconButton(
                              tooltip: prefs.gridView
                                  ? 'Chuyển sang dạng danh sách'
                                  : 'Chuyển sang dạng lưới',
                              visualDensity: VisualDensity.compact,
                              icon: Icon(
                                prefs.gridView
                                    ? Icons.view_list_outlined
                                    : Icons.grid_view_outlined,
                                size: 17,
                              ),
                              onPressed: () =>
                                  prefsCtrl.update(gridView: !prefs.gridView),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  // Category chips + search bar
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                    child: Wrap(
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
                                selectedColor: RemoteStitchColors.clinicalTeal
                                    .withValues(alpha: 0.18),
                                onSelected: (_) => category.value = 0,
                              ),
                            ChoiceChip(
                              label: Text(
                                'Đã quét LAN (${prefs.lanPeers.length})',
                              ),
                              selected: category.value == 1,
                              selectedColor: RemoteStitchColors.clinicalTeal
                                  .withValues(alpha: 0.18),
                              onSelected: (_) => category.value = 1,
                            ),
                            ChoiceChip(
                              label: Text(
                                'Yêu thích (${prefs.favoriteCodes.length})',
                              ),
                              selected: category.value == 2,
                              selectedColor: RemoteStitchColors.clinicalTeal
                                  .withValues(alpha: 0.18),
                              onSelected: (_) => category.value = 2,
                            ),
                            ChoiceChip(
                              label: Text(
                                'Gần đây (${prefs.recentPeers.length})',
                              ),
                              selected: category.value == 3,
                              selectedColor: RemoteStitchColors.clinicalTeal
                                  .withValues(alpha: 0.18),
                              onSelected: (_) => category.value = 3,
                            ),
                          ],
                        ),
                        if (category.value == 0 && canControl)
                          FilterChip(
                            label: const Text('Chỉ Online'),
                            selected: dir.onlineOnly,
                            selectedColor: RemoteStitchColors.statusGreen
                                .withValues(alpha: 0.18),
                            onSelected: (v) => ref
                                .read(remoteDirectoryProvider.notifier)
                                .setOnlineOnly(v),
                          ),
                      ],
                    ),
                  ),
                  if (category.value == 0 && canControl)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                      child: TextField(
                        decoration: InputDecoration(
                          isDense: true,
                          filled: true,
                          fillColor: cardBg,
                          prefixIcon: const Icon(Icons.search, size: 17),
                          hintText:
                              'Lọc theo tên máy, khoa/phòng, IP hoặc mã thiết bị',
                        ),
                        onChanged: (v) => ref
                            .read(remoteDirectoryProvider.notifier)
                            .setQuery(v),
                      ),
                    ),
                  Divider(height: 1, color: hairline),
                  Expanded(
                    child: _buildCategoryContent(
                      context,
                      ref,
                      category.value,
                      dir,
                      prefs,
                      prefsCtrl,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryContent(
    BuildContext context,
    WidgetRef ref,
    int category,
    RemoteDirectoryState dir,
    RemoteClientPrefs prefs,
    RemoteClientPrefsController prefsCtrl,
  ) {
    final textSecondary = RemoteStitchColors.textSecondaryOf(context);
    if (category == 1) {
      if (prefs.lanPeers.isEmpty) {
        return Center(
          child: Text(
            'Chưa phát hiện thiết bị LAN. Nhấn "Quét LAN" để dò máy trạm cùng mạng nội bộ.',
            style: TextStyle(color: textSecondary, fontSize: 13),
          ),
        );
      }
      return ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: prefs.lanPeers.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (_, idx) {
          final peer = prefs.lanPeers[idx];
          return Card(
            child: ListTile(
              leading: const Icon(
                Icons.lan_outlined,
                color: RemoteStitchColors.clinicalTeal,
              ),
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
            style: TextStyle(color: textSecondary, fontSize: 13),
          ),
        );
      }
      return ListView(
        padding: const EdgeInsets.all(12),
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
            style: TextStyle(color: textSecondary, fontSize: 13),
          ),
        );
      }
      return ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: prefs.recentPeers.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (_, idx) {
          final rp = prefs.recentPeers[idx];
          return Card(
            child: ListTile(
              leading: Icon(Icons.history_rounded, color: textSecondary),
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

    if (!canControl) {
      return Center(
        child: Text(
          'Cần đăng nhập tài khoản có quyền devices:control để xem danh sách máy trạm quản lý.',
          style: TextStyle(color: textSecondary, fontSize: 13),
          textAlign: TextAlign.center,
        ),
      );
    }
    if (dir.loading) {
      return const Center(
        child: CircularProgressIndicator(
          color: RemoteStitchColors.clinicalTeal,
        ),
      );
    }
    if (dir.filtered.isEmpty) {
      return Center(
        child: Text(
          'Không tìm thấy máy trạm phù hợp.',
          style: TextStyle(color: textSecondary, fontSize: 13),
        ),
      );
    }

    if (prefs.gridView) {
      return GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 300,
          mainAxisExtent: 146,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
        ),
        itemCount: dir.filtered.length,
        itemBuilder: (_, idx) {
          final d = dir.filtered[idx];
          return _ManagedDeviceCard(
            device: d,
            isFav: prefs.favoriteCodes.contains(d.deviceCode),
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
      padding: const EdgeInsets.all(12),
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
    final hairline = RemoteStitchColors.hairlineOf(context);
    final textPrimary = RemoteStitchColors.textPrimaryOf(context);
    final textSecondary = RemoteStitchColors.textSecondaryOf(context);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: RemoteStitchColors.cardOf(context),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: device.isOnline
                      ? RemoteStitchColors.statusGreen
                      : RemoteStitchColors.statusRed,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  device.hostname.isNotEmpty
                      ? device.hostname
                      : device.deviceCode,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    color: textPrimary,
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
                    color: RemoteStitchColors.emergencyRed.withValues(
                      alpha: 0.14,
                    ),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text(
                    'VIP',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: RemoteStitchColors.emergencyRed,
                    ),
                  ),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                icon: Icon(
                  isFav ? Icons.star_rounded : Icons.star_outline_rounded,
                  size: 17,
                  color: isFav ? Colors.amber : textSecondary,
                ),
                onPressed: onToggleFav,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            formatDeviceCode(device.deviceCode),
            style: const TextStyle(
              fontSize: 13,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w700,
              color: RemoteStitchColors.idTeal,
            ),
          ),
          Text(
            '${device.ipAddress}${device.note.isNotEmpty ? ' · ${device.note}' : ''}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: textSecondary),
          ),
          const Spacer(),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: RemoteStitchColors.clinicalTeal,
                    foregroundColor: Colors.white,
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
                icon: const Icon(
                  Icons.power_settings_new_rounded,
                  size: 17,
                  color: RemoteStitchColors.clinicalTeal,
                ),
                onPressed: onWol,
              ),
            ],
          ),
        ],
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
    final textSecondary = RemoteStitchColors.textSecondaryOf(context);
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: Icon(
          Icons.desktop_windows_outlined,
          color: device.isOnline
              ? RemoteStitchColors.statusGreen
              : textSecondary,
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
                  color: RemoteStitchColors.emergencyRed.withValues(
                    alpha: 0.14,
                  ),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  'VIP',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: RemoteStitchColors.emergencyRed,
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
                color: isFav ? Colors.amber : textSecondary,
              ),
              onPressed: onToggleFav,
            ),
            if (canControl) ...[
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: RemoteStitchColors.clinicalTeal,
                  foregroundColor: Colors.white,
                ),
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
              icon: const Icon(
                Icons.power_settings_new_rounded,
                size: 18,
                color: RemoteStitchColors.clinicalTeal,
              ),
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
    final hairline = RemoteStitchColors.hairlineOf(context);
    final ctrl = ref.read(remoteSessionProvider.notifier);

    return Column(
      children: [
        Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: RemoteStitchColors.cardHeaderOf(context),
            border: Border(bottom: BorderSide(color: hairline)),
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
                        selectedColor: RemoteStitchColors.clinicalTeal
                            .withValues(alpha: 0.18),
                        label: const Text('Chỉ xem'),
                        selected: viewOnly,
                        onSelected: (_) => onToggleViewOnly(),
                      ),
                      const SizedBox(width: 6),
                      FilterChip(
                        visualDensity: VisualDensity.compact,
                        selectedColor: RemoteStitchColors.clinicalTeal
                            .withValues(alpha: 0.18),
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
                          color: RemoteStitchColors.clinicalTeal,
                        ),
                        label: Text(
                          viewMode == 'fit' ? 'Vừa khung' : 'Tỷ lệ 1:1',
                        ),
                        onPressed: onToggleFitMode,
                      ),
                      const SizedBox(width: 6),
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(
                          Icons.tune_outlined,
                          size: 15,
                          color: RemoteStitchColors.clinicalTeal,
                        ),
                        label: const Text('Chất lượng'),
                        onPressed: onOpenQuality,
                      ),
                      if (showHud && session.width > 0) ...[
                        const SizedBox(width: 10),
                        Text(
                          '${session.width}x${session.height} · ${session.fps.toStringAsFixed(0)} FPS · ${session.rttMs} ms · ${(session.activeCodec ?? 'auto').toUpperCase()}',
                          style: AppTheme.tabular(
                            TextStyle(
                              fontSize: 11,
                              color: RemoteStitchColors.textSecondaryOf(
                                context,
                              ),
                            ),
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
                icon: const Icon(
                  Icons.call_end_rounded,
                  size: 18,
                  color: RemoteStitchColors.emergencyRed,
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
              const CircularProgressIndicator(
                color: RemoteStitchColors.clinicalTeal,
              ),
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

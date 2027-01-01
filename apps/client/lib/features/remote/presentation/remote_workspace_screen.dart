import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/config/app_build_info.dart';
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
import 'remote_input_codec.dart';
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
    final canViewDevices = auth.user?.canViewDevices ?? false;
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
      if (isAuthenticated && canViewDevices) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          ref.read(remoteDirectoryProvider.notifier).refreshDevices();
        });
      }
      return null;
    }, [isAuthenticated, canViewDevices]);

    final showingHome = useState(true);
    final connectMode = useState('desktop');
    final viewOnlyActive = useState(false);
    final privacyActive = useState(clientPrefs.privacyCurtainOnConnect);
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
      String? passwordOverride,
      bool skipPasswordPrompt = false,
    }) async {
      final code = rawCode.trim();
      if (code.isEmpty || !canControl) return;
      String? effectivePassword = passwordOverride;
      if (isDirectLanIpTarget(code) &&
          !skipPasswordPrompt &&
          effectivePassword == null) {
        final serverPw = await ref
            .read(remoteSessionProvider.notifier)
            .lookupServerDevicePassword(ipAddress: code);
        if (!context.mounted) return;
        if (serverPw != null && serverPw.isNotEmpty) {
          effectivePassword = serverPw;
        } else {
          final savedPw = clientPrefsCtrl.getSavedPassword(code);
          if (savedPw != null && savedPw.isNotEmpty) {
            effectivePassword = savedPw;
          } else {
            final res = await showDialog<DirectLanPasswordResult>(
              context: context,
              builder: (_) => DirectLanPasswordDialog(
                target: code,
                displayName: displayName,
              ),
            );
            if (res == null || !context.mounted) return;
            if (res.savePassword && res.password.isNotEmpty) {
              await clientPrefsCtrl.saveDevicePassword(code, res.password);
            } else if (res.clearSaved) {
              await clientPrefsCtrl.removeDevicePassword(code);
            }
            if (!context.mounted) return;
            effectivePassword = res.password.isEmpty ? null : res.password;
          }
        }
      }
      final mode = modeOverride ?? connectMode.value;
      final ok = await ref
          .read(remoteSessionProvider.notifier)
          .connectByDeviceCode(
            code,
            displayName: displayName,
            mode: mode,
            password: effectivePassword,
          );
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
                          .toggleOption(
                            active.targetDeviceCode,
                            name: 'privacy_mode',
                            value: next,
                          );
                    },
                    onToggleFitMode: () {
                      clientPrefsCtrl.update(
                        viewMode: clientPrefs.viewMode == 'fit'
                            ? 'original'
                            : 'fit',
                      );
                    },
                    onOpenQuality: () {
                      final activeDisplay = active.activeDisplayInfo;
                      final displayWidth = activeDisplay?.width ?? active.width;
                      final displayHeight =
                          activeDisplay?.height ?? active.height;
                      showDialog<void>(
                        context: context,
                        builder: (_) => RemoteQualityDialog(
                          initialQuality: active.qualityPreset,
                          initialCustomQuality: active.customQuality,
                          initialFps: active.targetFps,
                          initialAdaptiveBitrate: active.adaptiveBitrate,
                          initialMaxWidth: active.maxWidth,
                          initialCodec: active.preferredCodec,
                          supportedCodecs: active.supportedCodecs,
                          peerCodecs: active.peerCodecs,
                          activeCodec: active.activeCodec,
                          codecHw: active.codecHw,
                          currentWidth: displayWidth,
                          currentHeight: displayHeight,
                          availableResolutions: active.activeDisplayResolutions,
                          canChangeResolution: !viewOnlyActive.value,
                          onApplyQuality: (sel) {
                            ref
                                .read(remoteSessionProvider.notifier)
                                .setQuality(
                                  active.targetDeviceCode,
                                  quality: sel.quality,
                                  customQuality: sel.customQuality,
                                  fps: sel.fps,
                                  adaptiveBitrate: sel.adaptiveBitrate,
                                  maxWidth: sel.maxWidth,
                                  codec: sel.codec,
                                );
                          },
                          onChangeResolution: (mode) {
                            ref
                                .read(remoteSessionProvider.notifier)
                                .changeResolution(
                                  active.targetDeviceCode,
                                  width: mode.width,
                                  height: mode.height,
                                  displayIndex: active.currentDisplay,
                                );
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
                                    canViewDevices: canViewDevices,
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
            version: AppBuildInfo.version,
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
    required this.canViewDevices,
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
  final bool canViewDevices;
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
    final category = useState(
      isAuthenticated && canViewDevices ? 0 : (canControl ? 1 : 2),
    );

    useEffect(() {
      if (category.value == 0 && !canViewDevices) {
        category.value = canControl ? 1 : 2;
      } else if (category.value == 1 && !canControl) {
        category.value = canViewDevices ? 0 : 2;
      }
      return null;
    }, [canViewDevices, canControl]);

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
          // Card 1: KẾT NỐI ĐẾN MÁY TRẠM KHÁC / REMOTE CONNECTION (only with devices:control)
          if (canControl) ...[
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
          ],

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
                            if (canControl)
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
                                          color:
                                              RemoteStitchColors.clinicalTeal,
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
                            if (canViewDevices)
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
                            if (canViewDevices)
                              ChoiceChip(
                                label: Text('Máy trạm (${dir.devices.length})'),
                                selected: category.value == 0,
                                selectedColor: RemoteStitchColors.clinicalTeal
                                    .withValues(alpha: 0.18),
                                onSelected: (_) => category.value = 0,
                              ),
                            if (canControl)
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
                        if (category.value == 0 && canViewDevices)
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
                  if (category.value == 0 && canViewDevices)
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
    final localCode = ref.watch(localHostProvider.select((s) => s.deviceCode));

    if (category == 1) {
      if (prefs.lanPeers.isEmpty) {
        return Center(
          child: Text(
            'Chưa phát hiện thiết bị LAN. Nhấn "Quét LAN" để dò máy trạm cùng mạng nội bộ.',
            style: TextStyle(color: textSecondary, fontSize: 13),
          ),
        );
      }
      final items = prefs.lanPeers
          .map(
            (peer) => _PeerViewItem(
              deviceCode: peer.deviceCode,
              hostname: peer.hostname,
              ipAddress: peer.ipAddress,
              subtitleTag: peer.osVersion.isNotEmpty
                  ? peer.osVersion
                  : 'Mạng LAN',
              isOnline: true,
              isLan: true,
              isSelf:
                  localCode.isNotEmpty && peer.deviceCode == localCode.trim(),
            ),
          )
          .toList();
      return _buildPeerCollection(context, items, prefs, prefsCtrl);
    }

    if (category == 2) {
      final byCode = <String, ManagedDeviceItem>{
        for (final d in dir.devices) d.deviceCode: d,
      };
      final lanByCode = <String, LanDiscoveredPeer>{
        for (final p in prefs.lanPeers) p.deviceCode: p,
      };
      final items = prefs.favoriteCodes.map((code) {
        final d = byCode[code];
        if (d != null) {
          return _PeerViewItem(
            deviceCode: d.deviceCode,
            hostname: d.hostname,
            ipAddress: d.ipAddress,
            subtitleTag: d.note,
            isOnline: d.isOnline,
            isVip: d.isVip,
            isSelf: localCode.isNotEmpty && d.deviceCode == localCode.trim(),
          );
        }
        final lp = lanByCode[code];
        return _PeerViewItem(
          deviceCode: code,
          hostname: lp?.hostname ?? '',
          ipAddress: lp?.ipAddress ?? '',
          subtitleTag: lp != null ? 'Mạng LAN' : 'Yêu thích',
          isOnline: lp != null,
          isLan: lp != null,
          isSelf: localCode.isNotEmpty && code == localCode.trim(),
        );
      }).toList();
      if (items.isEmpty) {
        return Center(
          child: Text(
            'Chưa có thiết bị yêu thích. Nhấn biểu tượng ★ trên máy trạm để ghim.',
            style: TextStyle(color: textSecondary, fontSize: 13),
          ),
        );
      }
      return _buildPeerCollection(context, items, prefs, prefsCtrl);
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
      final items = prefs.recentPeers
          .map(
            (rp) => _PeerViewItem(
              deviceCode: rp.deviceCode,
              hostname: rp.hostname,
              ipAddress: rp.ipAddress,
              subtitleTag: 'Gần đây',
              isOnline: true,
              isSelf:
                  localCode.isNotEmpty && rp.deviceCode == localCode.trim(),
            ),
          )
          .toList();
      return _buildPeerCollection(context, items, prefs, prefsCtrl);
    }

    if (!canViewDevices) {
      return Center(
        child: Text(
          'Cần đăng nhập tài khoản có quyền devices:view để xem danh sách máy trạm quản lý.',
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

    final items = dir.filtered
        .map(
          (d) => _PeerViewItem(
            deviceCode: d.deviceCode,
            hostname: d.hostname,
            ipAddress: d.ipAddress,
            subtitleTag: d.note,
            isOnline: d.isOnline,
            isVip: d.isVip,
            isSelf: localCode.isNotEmpty && d.deviceCode == localCode.trim(),
          ),
        )
        .toList();
    return _buildPeerCollection(context, items, prefs, prefsCtrl);
  }

  Widget _buildPeerCollection(
    BuildContext context,
    List<_PeerViewItem> items,
    RemoteClientPrefs prefs,
    RemoteClientPrefsController prefsCtrl,
  ) {
    void copyText(String value, String label) {
      if (value.trim().isEmpty) return;
      Clipboard.setData(ClipboardData(text: value));
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Đã sao chép $label.'),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
    }

    void handleAction(_PeerViewItem item, String action) {
      switch (action) {
        case 'connect':
          onConnect(item.deviceCode, displayName: item.hostname);
          break;
        case 'file_transfer':
          onConnect(
            item.deviceCode,
            displayName: item.hostname,
            mode: 'file_transfer',
          );
          break;
        case 'favorite':
          prefsCtrl.toggleFavorite(item.deviceCode);
          break;
        case 'wol':
          onOpenWol();
          break;
        case 'copy_id':
          copyText(item.deviceCode, 'mã máy ${formatDeviceCode(item.deviceCode)}');
          break;
        case 'copy_ip':
          copyText(item.ipAddress, 'địa chỉ IP ${item.ipAddress}');
          break;
        case 'clear_saved_pw':
          if (item.ipAddress.isNotEmpty) {
            prefsCtrl.removeDevicePassword(item.ipAddress);
          }
          prefsCtrl.removeDevicePassword(item.deviceCode);
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  'Đã xóa mật khẩu đã lưu cho ${item.displayName}.',
                ),
                behavior: SnackBarBehavior.floating,
              ),
            );
          break;
      }
    }

    if (prefs.gridView) {
      return GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 310,
          mainAxisExtent: 184,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
        ),
        itemCount: items.length,
        itemBuilder: (_, idx) {
          final item = items[idx];
          final isFav = prefs.favoriteCodes.contains(item.deviceCode);
          return _WorkstationPeerCard(
            item: item,
            isFav: isFav,
            canControl: canControl,
            onPrimaryTap: () => canControl
                ? onConnect(item.deviceCode, displayName: item.hostname)
                : copyText(
                    item.deviceCode,
                    'mã máy ${formatDeviceCode(item.deviceCode)}',
                  ),
            onAction: (action) => handleAction(item, action),
          );
        },
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, idx) {
        final item = items[idx];
        final isFav = prefs.favoriteCodes.contains(item.deviceCode);
        return _WorkstationPeerRow(
          item: item,
          isFav: isFav,
          canControl: canControl,
          onPrimaryTap: () => canControl
              ? onConnect(item.deviceCode, displayName: item.hostname)
              : copyText(
                  item.deviceCode,
                  'mã máy ${formatDeviceCode(item.deviceCode)}',
                ),
          onAction: (action) => handleAction(item, action),
        );
      },
    );
  }
}

final class _PeerViewItem {
  const _PeerViewItem({
    required this.deviceCode,
    this.hostname = '',
    this.ipAddress = '',
    this.subtitleTag = '',
    this.isOnline = false,
    this.isVip = false,
    this.isLan = false,
    this.isSelf = false,
  });

  final String deviceCode;
  final String hostname;
  final String ipAddress;
  final String subtitleTag;
  final bool isOnline;
  final bool isVip;
  final bool isLan;
  final bool isSelf;

  String get displayName =>
      hostname.trim().isNotEmpty ? hostname.trim() : deviceCode;
}

class _WorkstationPeerCard extends StatelessWidget {
  const _WorkstationPeerCard({
    required this.item,
    required this.isFav,
    required this.canControl,
    required this.onPrimaryTap,
    required this.onAction,
  });

  final _PeerViewItem item;
  final bool isFav;
  final bool canControl;
  final VoidCallback onPrimaryTap;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    final hairline = RemoteStitchColors.hairlineOf(context);
    final surface = RemoteStitchColors.surfaceOf(context);
    final cardBg = RemoteStitchColors.cardOf(context);
    final textPrimary = RemoteStitchColors.textPrimaryOf(context);
    final textSecondary = RemoteStitchColors.textSecondaryOf(context);
    final statusColor = item.isOnline
        ? RemoteStitchColors.statusGreen
        : RemoteStitchColors.statusRed;

    return Material(
      color: surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: item.isSelf
              ? RemoteStitchColors.clinicalTeal.withValues(alpha: 0.45)
              : hairline,
          width: item.isSelf ? 1.3 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPrimaryTap,
        hoverColor: RemoteStitchColors.clinicalTeal.withValues(alpha: 0.04),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 11, 8, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top row: icon badge + status dot + hostname + badges + star + menu
              Row(
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: RemoteStitchColors.clinicalTeal.withValues(
                            alpha: 0.1,
                          ),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          Icons.desktop_windows_rounded,
                          size: 16,
                          color: RemoteStitchColors.clinicalTeal,
                        ),
                      ),
                      Positioned(
                        right: -2,
                        bottom: -2,
                        child: Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: statusColor,
                            shape: BoxShape.circle,
                            border: Border.all(color: surface, width: 1.5),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      item.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                        color: textPrimary,
                      ),
                    ),
                  ),
                  if (item.isSelf)
                    Container(
                      margin: const EdgeInsets.only(left: 4),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: RemoteStitchColors.clinicalTeal.withValues(
                          alpha: 0.12,
                        ),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'Máy này',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: RemoteStitchColors.clinicalTeal,
                        ),
                      ),
                    )
                  else if (item.isVip)
                    Container(
                      margin: const EdgeInsets.only(left: 4),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: RemoteStitchColors.emergencyRed.withValues(
                          alpha: 0.14,
                        ),
                        borderRadius: BorderRadius.circular(6),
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
                    tooltip: isFav ? 'Bỏ yêu thích' : 'Thêm vào yêu thích',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 26,
                      minHeight: 26,
                    ),
                    icon: Icon(
                      isFav ? Icons.star_rounded : Icons.star_outline_rounded,
                      size: 17,
                      color: isFav
                          ? RemoteStitchColors.statusAmber
                          : textSecondary,
                    ),
                    onPressed: () => onAction('favorite'),
                  ),
                  _PeerContextMenu(
                    item: item,
                    isFav: isFav,
                    canControl: canControl,
                    onAction: onAction,
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Middle row: formatted 9-digit monospace ID + inline copy button
              Row(
                children: [
                  Expanded(
                    child: Text(
                      formatDeviceCode(item.deviceCode),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.tabular(
                        const TextStyle(
                          fontSize: 16,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                          color: RemoteStitchColors.idTeal,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Sao chép ID',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 26,
                      minHeight: 26,
                    ),
                    icon: Icon(
                      Icons.copy_rounded,
                      size: 14,
                      color: textSecondary,
                    ),
                    onPressed: () => onAction('copy_id'),
                  ),
                ],
              ),
              const SizedBox(height: 4),

              // Meta pills: IP address + source/note tag
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (item.ipAddress.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: hairline),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.lan_outlined,
                            size: 11,
                            color: textSecondary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            item.ipAddress,
                            style: AppTheme.tabular(
                              TextStyle(
                                fontSize: 11,
                                fontFamily: 'monospace',
                                color: textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (item.subtitleTag.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: item.isLan
                            ? RemoteStitchColors.clinicalTeal.withValues(
                                alpha: 0.09,
                              )
                            : cardBg,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        item.subtitleTag,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: item.isLan
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: item.isLan
                              ? RemoteStitchColors.clinicalTeal
                              : textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
              const Spacer(),

              // Bottom action bar
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: canControl
                          ? FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor:
                                    RemoteStitchColors.clinicalTeal,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                  horizontal: 10,
                                ),
                                minimumSize: const Size(0, 30),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(7),
                                ),
                              ),
                              onPressed: () => onAction('connect'),
                              icon: const Icon(
                                Icons.play_arrow_rounded,
                                size: 15,
                              ),
                              label: const Text(
                                'Điều khiển',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            )
                          : OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: textPrimary,
                                side: BorderSide(color: hairline),
                                backgroundColor: cardBg,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                  horizontal: 10,
                                ),
                                minimumSize: const Size(0, 30),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(7),
                                ),
                              ),
                              onPressed: () => onAction('copy_id'),
                              icon: const Icon(
                                Icons.copy_rounded,
                                size: 13,
                                color: RemoteStitchColors.clinicalTeal,
                              ),
                              label: const Text(
                                'Sao chép ID',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                    ),
                    if (canControl) ...[
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: 'Truyền tệp',
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints(
                          minWidth: 30,
                          minHeight: 30,
                        ),
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          Icons.folder_copy_outlined,
                          size: 16,
                          color: textSecondary,
                        ),
                        onPressed: () => onAction('file_transfer'),
                      ),
                      IconButton(
                        tooltip: 'Bật máy (WOL)',
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints(
                          minWidth: 30,
                          minHeight: 30,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(
                          Icons.power_settings_new_rounded,
                          size: 16,
                          color: RemoteStitchColors.clinicalTeal,
                        ),
                        onPressed: () => onAction('wol'),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkstationPeerRow extends StatelessWidget {
  const _WorkstationPeerRow({
    required this.item,
    required this.isFav,
    required this.canControl,
    required this.onPrimaryTap,
    required this.onAction,
  });

  final _PeerViewItem item;
  final bool isFav;
  final bool canControl;
  final VoidCallback onPrimaryTap;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    final hairline = RemoteStitchColors.hairlineOf(context);
    final surface = RemoteStitchColors.surfaceOf(context);
    final cardBg = RemoteStitchColors.cardOf(context);
    final textPrimary = RemoteStitchColors.textPrimaryOf(context);
    final textSecondary = RemoteStitchColors.textSecondaryOf(context);
    final statusColor = item.isOnline
        ? RemoteStitchColors.statusGreen
        : RemoteStitchColors.statusRed;

    return Material(
      color: surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: item.isSelf
              ? RemoteStitchColors.clinicalTeal.withValues(alpha: 0.45)
              : hairline,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPrimaryTap,
        hoverColor: RemoteStitchColors.clinicalTeal.withValues(alpha: 0.04),
        child: SizedBox(
          height: 54,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: RemoteStitchColors.clinicalTeal.withValues(
                          alpha: 0.1,
                        ),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: const Icon(
                        Icons.desktop_windows_rounded,
                        size: 15,
                        color: RemoteStitchColors.clinicalTeal,
                      ),
                    ),
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: statusColor,
                          shape: BoxShape.circle,
                          border: Border.all(color: surface, width: 1.5),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 112,
                  child: Text(
                    formatDeviceCode(item.deviceCode),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.tabular(
                      const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: RemoteStitchColors.idTeal,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          item.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: textPrimary,
                          ),
                        ),
                      ),
                      if (item.isSelf)
                        Container(
                          margin: const EdgeInsets.only(left: 6),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: RemoteStitchColors.clinicalTeal.withValues(
                              alpha: 0.12,
                            ),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: const Text(
                            'Máy này',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: RemoteStitchColors.clinicalTeal,
                            ),
                          ),
                        )
                      else if (item.isVip)
                        Container(
                          margin: const EdgeInsets.only(left: 6),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: RemoteStitchColors.emergencyRed.withValues(
                              alpha: 0.14,
                            ),
                            borderRadius: BorderRadius.circular(5),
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
                ),
                if (item.ipAddress.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(right: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: hairline),
                    ),
                    child: Text(
                      item.ipAddress,
                      style: AppTheme.tabular(
                        TextStyle(
                          fontSize: 11,
                          fontFamily: 'monospace',
                          color: textSecondary,
                        ),
                      ),
                    ),
                  ),
                IconButton(
                  tooltip: isFav ? 'Bỏ yêu thích' : 'Thêm vào yêu thích',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    isFav ? Icons.star_rounded : Icons.star_outline_rounded,
                    size: 17,
                    color: isFav
                        ? RemoteStitchColors.statusAmber
                        : textSecondary,
                  ),
                  onPressed: () => onAction('favorite'),
                ),
                if (canControl)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: RemoteStitchColors.clinicalTeal,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 30),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => onAction('connect'),
                      child: const Text(
                        'Kết nối',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  )
                else
                  IconButton(
                    tooltip: 'Sao chép ID',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      Icons.copy_rounded,
                      size: 16,
                      color: textSecondary,
                    ),
                    onPressed: () => onAction('copy_id'),
                  ),
                _PeerContextMenu(
                  item: item,
                  isFav: isFav,
                  canControl: canControl,
                  onAction: onAction,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PeerContextMenu extends ConsumerWidget {
  const _PeerContextMenu({
    required this.item,
    required this.isFav,
    required this.canControl,
    required this.onAction,
  });

  final _PeerViewItem item;
  final bool isFav;
  final bool canControl;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final savedTargets = ref.watch(
      remoteClientPrefsProvider.select((p) => p.savedPasswordTargets),
    );
    final hasSavedPw =
        savedTargets.contains(item.deviceCode) ||
        (item.ipAddress.isNotEmpty && savedTargets.contains(item.ipAddress));
    return PopupMenuButton<String>(
      tooltip: 'Tùy chọn thiết bị',
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
      icon: Icon(
        Icons.more_vert_outlined,
        size: 16,
        color: RemoteStitchColors.textSecondaryOf(context),
      ),
      onSelected: onAction,
      itemBuilder: (_) => [
        if (canControl) ...[
          const PopupMenuItem(
            value: 'connect',
            child: Text('Điều khiển màn hình'),
          ),
          const PopupMenuItem(
            value: 'file_transfer',
            child: Text('Truyền tệp tin'),
          ),
          const PopupMenuItem(value: 'wol', child: Text('Bật máy từ xa (WOL)')),
        ],
        PopupMenuItem(
          value: 'favorite',
          child: Text(isFav ? 'Bỏ yêu thích' : 'Thêm vào yêu thích'),
        ),
        const PopupMenuItem(value: 'copy_id', child: Text('Sao chép ID')),
        if (item.ipAddress.isNotEmpty)
          const PopupMenuItem(value: 'copy_ip', child: Text('Sao chép IP')),
        if (hasSavedPw)
          const PopupMenuItem(
            value: 'clear_saved_pw',
            child: Text('Xóa mật khẩu đã lưu'),
          ),
      ],
    );
  }
}

class _ActiveRemoteViewerPane extends HookConsumerWidget {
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

  Future<void> _saveScreenshot(
    BuildContext context,
    RemoteSessionController ctrl,
  ) async {
    final bytes = session.rgba;
    if (bytes == null || session.width <= 0 || session.height <= 0) {
      ctrl.setSessionNotification(
        session.targetDeviceCode,
        'Chưa có khung hình để chụp ảnh.',
      );
      return;
    }
    try {
      final completer = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        bytes,
        session.width,
        session.height,
        ui.PixelFormat.rgba8888,
        completer.complete,
      );
      final img = await completer.future;
      final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      if (byteData == null) {
        throw StateError('PNG encoding failed');
      }
      final png = byteData.buffer.asUint8List();
      final home =
          Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
      final baseDir = (home != null && home.isNotEmpty)
          ? Directory('$home${Platform.pathSeparator}Pictures${Platform.pathSeparator}BVDKKH-Workspace')
          : Directory('${Directory.systemTemp.path}${Platform.pathSeparator}BVDKKH-Workspace');
      await baseDir.create(recursive: true);
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-');
      final filePath =
          '${baseDir.path}${Platform.pathSeparator}remote_${session.targetDeviceCode}_$stamp.png';
      await File(filePath).writeAsBytes(png);
      ctrl.setSessionNotification(
        session.targetDeviceCode,
        'Đã lưu ảnh chụp màn hình: $filePath',
      );
    } catch (e) {
      ctrl.setSessionNotification(
        session.targetDeviceCode,
        'Không thể lưu ảnh chụp màn hình: $e',
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hairline = RemoteStitchColors.hairlineOf(context);
    final ctrl = ref.read(remoteSessionProvider.notifier);
    final whiteboardMode = useState(false);
    final brushColor = useState<Color>(RemoteStitchColors.clinicalTeal);
    final showChat = useState(false);
    final seenChatCount = useState(session.chatMessages.length);
    final chatCtrl = useTextEditingController();

    useEffect(() {
      if (showChat.value) {
        seenChatCount.value = session.chatMessages.length;
      }
      return null;
    }, [showChat.value, session.chatMessages.length]);

    useEffect(() {
      final note = session.notificationMessage;
      if (note != null && note.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(note),
                behavior: SnackBarBehavior.floating,
              ),
            );
          ctrl.clearSessionNotification(session.targetDeviceCode);
        });
      }
      return null;
    }, [session.notificationMessage]);

    final unreadChat = showChat.value
        ? 0
        : math.max(0, session.chatMessages.length - seenChatCount.value);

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
                        label: Text(
                          'Chất lượng · ${RemoteClientPrefs.qualityPresetLabel(session.qualityPreset)}',
                        ),
                        onPressed: onOpenQuality,
                      ),
                      if (session.displays.length > 1) ...[
                        const SizedBox(width: 6),
                        for (final d in session.displays)
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: ChoiceChip(
                              visualDensity: VisualDensity.compact,
                              label: Text('Màn ${d.index + 1}'),
                              selected: session.currentDisplay == d.index,
                              onSelected: (sel) {
                                if (sel) {
                                  ctrl.switchDisplay(
                                    session.targetDeviceCode,
                                    d.index,
                                  );
                                }
                              },
                            ),
                          ),
                      ],
                      if (showHud && session.width > 0) ...[
                        const SizedBox(width: 10),
                        Text(
                          '${session.width}x${session.height} · ${session.fps.toStringAsFixed(0)} FPS · ${session.rttMs ?? 0} ms · ${(session.activeCodec ?? 'auto').toUpperCase()}${session.activeCodec != null ? (session.codecHw ? ' (HW)' : ' (SW)') : ''}',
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
                key: const Key('viewer-clipboard-sync-button'),
                tooltip: 'Đồng bộ Clipboard tới máy đích',
                icon: const Icon(Icons.content_paste_go_outlined, size: 18),
                onPressed: () =>
                    ctrl.syncClipboardNow(session.targetDeviceCode),
              ),
              IconButton(
                key: const Key('viewer-keyboard-grab-toggle'),
                tooltip: session.grabSystemKeys
                    ? 'Đang khóa phím hệ thống (Win, Alt+Tab) cho máy từ xa'
                    : 'Bật khóa phím hệ thống (Win, Alt+Tab) cho máy từ xa',
                icon: Icon(
                  session.grabSystemKeys
                      ? Icons.keyboard_outlined
                      : Icons.keyboard_hide_outlined,
                  size: 18,
                  color: session.grabSystemKeys
                      ? RemoteStitchColors.clinicalTeal
                      : null,
                ),
                onPressed: () =>
                    ctrl.toggleGrabSystemKeys(session.targetDeviceCode),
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
                key: const Key('viewer-whiteboard-toggle'),
                tooltip: 'Bảng vẽ ghi chú',
                icon: Icon(
                  Icons.draw_outlined,
                  size: 18,
                  color: whiteboardMode.value
                      ? RemoteStitchColors.clinicalTeal
                      : null,
                ),
                onPressed: () => whiteboardMode.value = !whiteboardMode.value,
              ),
              IconButton(
                key: const Key('viewer-screenshot-button'),
                tooltip: 'Chụp ảnh màn hình',
                icon: const Icon(Icons.camera_alt_outlined, size: 18),
                onPressed: () => _saveScreenshot(context, ctrl),
              ),
              IconButton(
                key: const Key('viewer-chat-toggle'),
                tooltip: 'Trò chuyện phiên',
                icon: Badge(
                  isLabelVisible: unreadChat > 0,
                  label: Text('$unreadChat'),
                  child: Icon(
                    Icons.chat_outlined,
                    size: 18,
                    color: showChat.value
                        ? RemoteStitchColors.clinicalTeal
                        : null,
                  ),
                ),
                onPressed: () => showChat.value = !showChat.value,
              ),
              IconButton(
                tooltip: 'Truyền tệp tin',
                icon: const Icon(Icons.folder_copy_outlined, size: 18),
                onPressed: ctrl.toggleFileTransfer,
              ),
              PopupMenuButton<String>(
                key: const Key('viewer-system-actions-menu'),
                tooltip: 'Thao tác hệ thống',
                icon: const Icon(Icons.more_horiz_outlined, size: 18),
                onSelected: (action) async {
                  if (action == 'block_input') {
                    ctrl.toggleOption(
                      session.targetDeviceCode,
                      name: 'block_input',
                      value: !session.blockInput,
                    );
                  } else if (action == 'shutdown_device') {
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (dCtx) => AlertDialog(
                        title: const Text('Xác nhận tắt nguồn'),
                        content: Text(
                          'Bạn có chắc chắn muốn tắt nguồn máy trạm ${session.displayName.isNotEmpty ? session.displayName : session.targetDeviceCode}?',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(dCtx).pop(false),
                            child: const Text('Hủy'),
                          ),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: RemoteStitchColors.emergencyRed,
                            ),
                            onPressed: () => Navigator.of(dCtx).pop(true),
                            child: const Text('Tắt nguồn'),
                          ),
                        ],
                      ),
                    );
                    if (confirm == true) {
                      ctrl.sendSystemAction(
                        session.targetDeviceCode,
                        'shutdown_device',
                      );
                    }
                  } else {
                    ctrl.sendSystemAction(session.targetDeviceCode, action);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'ctrl_alt_del',
                    child: Text('Gửi Ctrl+Alt+Del'),
                  ),
                  const PopupMenuItem(
                    value: 'lock_screen',
                    child: Text('Khóa màn hình máy đích'),
                  ),
                  const PopupMenuItem(
                    value: 'switch_windows_session',
                    child: Text('Chuyển phiên Windows'),
                  ),
                  PopupMenuItem(
                    value: 'block_input',
                    child: Text(
                      session.blockInput
                          ? 'Bỏ chặn chuột phím máy đích'
                          : 'Chặn chuột phím máy đích',
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'elevate_direct',
                    child: Text('Yêu cầu nâng quyền UAC'),
                  ),
                  const PopupMenuItem(
                    value: 'restart_device',
                    child: Text('Khởi động lại máy đích'),
                  ),
                  const PopupMenuItem(
                    value: 'shutdown_device',
                    child: Text('Tắt nguồn máy đích'),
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
        if (whiteboardMode.value)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: RemoteStitchColors.surfaceOf(context),
              border: Border(bottom: BorderSide(color: hairline)),
            ),
            child: Row(
              children: [
                const Text('Chế độ vẽ ghi chú', style: TextStyle(fontSize: 12)),
                const SizedBox(width: 12),
                for (final c in const [
                  RemoteStitchColors.clinicalTeal,
                  RemoteStitchColors.emergencyRed,
                  Color(0xFFF59E0B),
                  Colors.white,
                ])
                  GestureDetector(
                    onTap: () => brushColor.value = c,
                    child: Container(
                      width: 18,
                      height: 18,
                      margin: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: brushColor.value == c
                              ? Colors.black
                              : Colors.black26,
                          width: brushColor.value == c ? 2 : 1,
                        ),
                      ),
                    ),
                  ),
                const Spacer(),
                TextButton(
                  onPressed: () =>
                      ctrl.clearWhiteboard(session.targetDeviceCode),
                  child: const Text('Xóa nét vẽ'),
                ),
              ],
            ),
          ),
        if (session.uacActive)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            color: const Color(0xFFF59E0B).withValues(alpha: 0.16),
            child: Row(
              children: [
                const Icon(
                  Icons.admin_panel_settings_outlined,
                  size: 16,
                  color: Color(0xFFD97706),
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Máy trạm đang hiển thị hộp thoại xác nhận quyền quản trị (UAC)',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                FilledButton(
                  onPressed: () => ctrl.sendSystemAction(
                    session.targetDeviceCode,
                    'elevate_direct',
                  ),
                  child: const Text('Nâng quyền'),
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
                  whiteboardEnabled: whiteboardMode.value,
                  activeBrushColor: brushColor.value,
                ),
              ),
              if (showChat.value)
                Container(
                  width: 280,
                  decoration: BoxDecoration(
                    color: RemoteStitchColors.surfaceOf(context),
                    border: Border(left: BorderSide(color: hairline)),
                  ),
                  child: Column(
                    children: [
                      Container(
                        height: 40,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          border: Border(bottom: BorderSide(color: hairline)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.chat_outlined, size: 15),
                            const SizedBox(width: 6),
                            const Expanded(
                              child: Text(
                                'Trò chuyện phiên',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.close, size: 16),
                              onPressed: () => showChat.value = false,
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: session.chatMessages.isEmpty
                            ? const Center(
                                child: Text(
                                  'Chưa có tin nhắn phiên.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.grey,
                                  ),
                                ),
                              )
                            : ListView.builder(
                                padding: const EdgeInsets.all(10),
                                itemCount: session.chatMessages.length,
                                itemBuilder: (_, i) {
                                  final m = session.chatMessages[i];
                                  return Align(
                                    alignment: m.isSelf
                                        ? Alignment.centerRight
                                        : Alignment.centerLeft,
                                    child: Container(
                                      margin: const EdgeInsets.only(bottom: 8),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: m.isSelf
                                            ? RemoteStitchColors.clinicalTeal
                                                  .withValues(alpha: 0.16)
                                            : RemoteStitchColors.cardHeaderOf(
                                                context,
                                              ),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            m.sender,
                                            style: const TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            m.text,
                                            style: const TextStyle(
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                      ),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          border: Border(top: BorderSide(color: hairline)),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                key: const Key('viewer-chat-input'),
                                controller: chatCtrl,
                                style: const TextStyle(fontSize: 12),
                                decoration: const InputDecoration(
                                  isDense: true,
                                  hintText: 'Nhập tin nhắn...',
                                  border: OutlineInputBorder(),
                                  contentPadding: EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 8,
                                  ),
                                ),
                                onSubmitted: (text) {
                                  ctrl.sendSessionChat(
                                    session.targetDeviceCode,
                                    text,
                                  );
                                  chatCtrl.clear();
                                },
                              ),
                            ),
                            const SizedBox(width: 6),
                            IconButton(
                              key: const Key('viewer-chat-send'),
                              icon: const Icon(Icons.send_outlined, size: 18),
                              onPressed: () {
                                ctrl.sendSessionChat(
                                  session.targetDeviceCode,
                                  chatCtrl.text,
                                );
                                chatCtrl.clear();
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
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

class _WhiteboardPainter extends CustomPainter {
  const _WhiteboardPainter({required this.strokes, required this.activePoints, required this.activeColor});

  final List<RemoteWhiteboardStroke> strokes;
  final List<Offset> activePoints;
  final Color activeColor;

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      if (s.points.length < 2) continue;
      final paint = Paint()
        ..color = Color(s.colorArgb)
        ..strokeWidth = s.width
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final path = Path()
        ..moveTo(s.points.first[0] * size.width, s.points.first[1] * size.height);
      for (final p in s.points.skip(1)) {
        path.lineTo(p[0] * size.width, p[1] * size.height);
      }
      canvas.drawPath(path, paint);
    }
    if (activePoints.length >= 2) {
      final paint = Paint()
        ..color = activeColor
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final path = Path()..moveTo(activePoints.first.dx, activePoints.first.dy);
      for (final p in activePoints.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _WhiteboardPainter oldDelegate) =>
      oldDelegate.strokes != strokes ||
      oldDelegate.activePoints != activePoints ||
      oldDelegate.activeColor != activeColor;
}

class _RemoteCanvasView extends HookConsumerWidget {
  const _RemoteCanvasView({
    required this.session,
    required this.viewOnly,
    required this.viewMode,
    this.whiteboardEnabled = false,
    this.activeBrushColor = RemoteStitchColors.clinicalTeal,
  });

  final RemoteSessionTabState session;
  final bool viewOnly;
  final String viewMode;
  final bool whiteboardEnabled;
  final Color activeBrushColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final decoded = useState<ui.Image?>(null);
    final focusNode = useFocusNode();
    final lastButtons = useRef<int>(0);
    final activeStroke = useState<List<Offset>>(const []);
    final trackpadSpeed = ref.watch(
      remoteClientPrefsProvider.select((p) => p.trackpadSpeed),
    );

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
          final wasEmpty = decoded.value == null;
          decoded.value?.dispose();
          decoded.value = img;
          if (wasEmpty && !viewOnly && !focusNode.hasFocus) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!cancelled && !viewOnly && !focusNode.hasFocus) {
                focusNode.requestFocus();
              }
            });
          }
        },
      );
      return () {
        cancelled = true;
      };
    }, [session.frameSeq]);

    if (decoded.value == null) {
      final ctrl = ref.read(remoteSessionProvider.notifier);
      final isDirect = isDirectLanIpTarget(session.targetDeviceCode);
      final hasError = session.lastError != null && !session.connecting;
      return ColoredBox(
        color: Colors.black,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasError) ...[
                  const Icon(
                    Icons.lock_outline,
                    size: 40,
                    color: Colors.amberAccent,
                  ),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: Text(
                      session.lastError!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      if (isDirect)
                        FilledButton.icon(
                          onPressed: () async {
                            final prefsCtrl = ref.read(
                              remoteClientPrefsProvider.notifier,
                            );
                            final savedPw =
                                prefsCtrl.getSavedPassword(
                                  session.targetDeviceCode,
                                ) ??
                                '';
                            final res =
                                await showDialog<DirectLanPasswordResult>(
                                  context: context,
                                  builder: (_) => DirectLanPasswordDialog(
                                    target: session.targetDeviceCode,
                                    displayName: session.displayName,
                                    errorHint: session.lastError,
                                    initialPassword: savedPw,
                                    hasSavedPassword: savedPw.isNotEmpty,
                                  ),
                                );
                            if (res == null) return;
                            if (res.savePassword && res.password.isNotEmpty) {
                              await prefsCtrl.saveDevicePassword(
                                session.targetDeviceCode,
                                res.password,
                              );
                            } else if (res.clearSaved) {
                              await prefsCtrl.removeDevicePassword(
                                session.targetDeviceCode,
                              );
                            }
                            await ctrl.connectByDeviceCode(
                              session.targetDeviceCode,
                              displayName: session.displayName,
                              password: res.password.isEmpty
                                  ? null
                                  : res.password,
                            );
                          },
                          icon: const Icon(Icons.key_outlined, size: 16),
                          label: const Text('Nhập mật khẩu & Thử lại'),
                        )
                      else
                        FilledButton.icon(
                          onPressed: () => ctrl.connectByDeviceCode(
                            session.targetDeviceCode,
                            displayName: session.displayName,
                          ),
                          icon: const Icon(Icons.refresh_outlined, size: 16),
                          label: const Text('Thử kết nối lại'),
                        ),
                      OutlinedButton(
                        onPressed: () =>
                            ctrl.disconnectSession(session.targetDeviceCode),
                        child: const Text('Đóng phiên'),
                      ),
                    ],
                  ),
                ] else ...[
                  const CircularProgressIndicator(
                    color: RemoteStitchColors.clinicalTeal,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    session.connecting
                        ? 'Đang kết nối E2EE tới ${session.targetDeviceCode}...'
                        : 'Đang chờ khung hình từ ${session.targetDeviceCode}...',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    final ctrl = ref.read(remoteSessionProvider.notifier);

    void dispatchMouse(Offset localPosition, Size viewportSize, int mask) {
      if (viewOnly || session.width <= 0 || session.height <= 0) return;
      final mapped = viewMode == 'original'
          ? (
              localPosition.dx.floor().clamp(0, session.width - 1),
              localPosition.dy.floor().clamp(0, session.height - 1),
            )
          : mapContainOffsetToRemote(
              localPosition: localPosition,
              viewportSize: viewportSize,
              frameWidth: session.width,
              frameHeight: session.height,
            );
      if (mapped == null) return;
      ctrl.sendRawInputJson(
        session.targetDeviceCode,
        encodeMouseInputJson(
          mask: mask,
          x: mapped.$1,
          y: mapped.$2,
          modifiers: currentRemoteModifiers(),
        ),
      );
    }

    void releaseHeldButtons(Offset localPosition, Size viewportSize) {
      final held = lastButtons.value;
      lastButtons.value = 0;
      if (viewOnly || held == 0) return;
      for (final bit in const [
        kPrimaryMouseButton,
        kSecondaryMouseButton,
        kMiddleMouseButton,
        kBackMouseButton,
        kForwardMouseButton,
      ]) {
        if ((held & bit) != 0) {
          final wireBtn = flutterMouseButtonToWire(bit);
          if (wireBtn != 0) {
            dispatchMouse(localPosition, viewportSize, (wireBtn << 3) | 2);
          }
        }
      }
    }

    Widget buildStage(Size viewportSize, BoxFit fit) {
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerHover: (e) => dispatchMouse(e.localPosition, viewportSize, 0),
        onPointerMove: (e) => dispatchMouse(e.localPosition, viewportSize, 0),
        onPointerDown: (e) {
          if (!focusNode.hasFocus) {
            focusNode.requestFocus();
          }
          if (viewOnly) return;
          final changed = e.buttons & ~lastButtons.value;
          lastButtons.value = e.buttons;
          for (final bit in const [
            kPrimaryMouseButton,
            kSecondaryMouseButton,
            kMiddleMouseButton,
            kBackMouseButton,
            kForwardMouseButton,
          ]) {
            if ((changed & bit) != 0) {
              final wireBtn = flutterMouseButtonToWire(bit);
              if (wireBtn != 0) {
                dispatchMouse(
                  e.localPosition,
                  viewportSize,
                  (wireBtn << 3) | 1,
                );
              }
            }
          }
        },
        onPointerUp: (e) {
          if (viewOnly) return;
          final changed = lastButtons.value & ~e.buttons;
          lastButtons.value = e.buttons;
          for (final bit in const [
            kPrimaryMouseButton,
            kSecondaryMouseButton,
            kMiddleMouseButton,
            kBackMouseButton,
            kForwardMouseButton,
          ]) {
            if ((changed & bit) != 0) {
              final wireBtn = flutterMouseButtonToWire(bit);
              if (wireBtn != 0) {
                dispatchMouse(
                  e.localPosition,
                  viewportSize,
                  (wireBtn << 3) | 2,
                );
              }
            }
          }
        },
        onPointerCancel: (e) =>
            releaseHeldButtons(e.localPosition, viewportSize),
        onPointerSignal: (e) {
          if (viewOnly || e is! PointerScrollEvent) return;
          if (viewMode != 'original') {
            final mapped = mapContainOffsetToRemote(
              localPosition: e.localPosition,
              viewportSize: viewportSize,
              frameWidth: session.width,
              frameHeight: session.height,
            );
            if (mapped == null) return;
          }
          final scale = (trackpadSpeed / 100.0).clamp(0.5, 2.0);
          var dyNotch = 0;
          if (e.scrollDelta.dy != 0) {
            dyNotch = -(e.scrollDelta.dy * scale / 40.0).round();
            if (dyNotch == 0) dyNotch = e.scrollDelta.dy > 0 ? -1 : 1;
          }
          var dxNotch = 0;
          if (e.scrollDelta.dx != 0) {
            dxNotch = (e.scrollDelta.dx * scale / 40.0).round();
            if (dxNotch == 0) dxNotch = e.scrollDelta.dx > 0 ? 1 : -1;
          }
          if (dyNotch == 0 && dxNotch == 0) return;
          ctrl.sendRawInputJson(
            session.targetDeviceCode,
            encodeMouseInputJson(
              mask: 3,
              x: dxNotch,
              y: dyNotch,
              modifiers: currentRemoteModifiers(),
            ),
          );
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            RawImage(
              image: decoded.value,
              fit: fit,
              filterQuality: FilterQuality.medium,
              width: viewportSize.width,
              height: viewportSize.height,
            ),
            if (session.whiteboardStrokes.isNotEmpty ||
                activeStroke.value.isNotEmpty)
              IgnorePointer(
                child: CustomPaint(
                  painter: _WhiteboardPainter(
                    strokes: session.whiteboardStrokes,
                    activePoints: activeStroke.value,
                    activeColor: activeBrushColor,
                  ),
                ),
              ),
            if (whiteboardEnabled)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (d) => activeStroke.value = [d.localPosition],
                onPanUpdate: (d) => activeStroke.value = [
                  ...activeStroke.value,
                  d.localPosition,
                ],
                onPanEnd: (_) {
                  final pts = activeStroke.value;
                  activeStroke.value = const [];
                  if (pts.length >= 2 &&
                      viewportSize.width > 0 &&
                      viewportSize.height > 0) {
                    final norm = pts
                        .map(
                          (o) => <double>[
                            (o.dx / viewportSize.width).clamp(0.0, 1.0),
                            (o.dy / viewportSize.height).clamp(0.0, 1.0),
                          ],
                        )
                        .toList();
                    ctrl.addWhiteboardStroke(
                      session.targetDeviceCode,
                      RemoteWhiteboardStroke(
                        strokeId: DateTime.now().microsecondsSinceEpoch
                            .toString(),
                        colorArgb: activeBrushColor.toARGB32(),
                        width: 3.0,
                        points: norm,
                      ),
                    );
                  }
                },
              ),
          ],
        ),
      );
    }

    return ColoredBox(
      color: Colors.black,
      child: Focus(
        focusNode: focusNode,
        autofocus: true,
        onKeyEvent: (_, event) {
          if (viewOnly) return KeyEventResult.ignored;
          final encoded = encodeKeyInputJson(event);
          if (encoded != null) {
            ctrl.sendRawInputJson(session.targetDeviceCode, encoded);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: viewMode == 'original' && session.width > 0 && session.height > 0
            ? SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SingleChildScrollView(
                  child: SizedBox(
                    width: session.width.toDouble(),
                    height: session.height.toDouble(),
                    child: buildStage(
                      Size(session.width.toDouble(), session.height.toDouble()),
                      BoxFit.fill,
                    ),
                  ),
                ),
              )
            : LayoutBuilder(
                builder: (_, box) => buildStage(box.biggest, BoxFit.contain),
              ),
      ),
    );
  }
}

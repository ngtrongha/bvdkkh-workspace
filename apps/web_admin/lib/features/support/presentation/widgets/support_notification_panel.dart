// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà
import 'dart:async';
import 'dart:math';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/security/app_permissions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../data/repositories/support_ticket_repository.dart';
import '../support_notification_controller.dart';
import '../support_ticket_manager.dart';
import '../notification_platform.dart';
import 'ticket_detail_dialog.dart';

class SupportNotificationPanel extends StatefulWidget {
  const SupportNotificationPanel({super.key, this.notificationPlatform});
  final NotificationPlatform? notificationPlatform;
  @override
  State<SupportNotificationPanel> createState() =>
      _SupportNotificationPanelState();
}

class _SupportNotificationPanelState extends State<SupportNotificationPanel>
    with WidgetsBindingObserver {
  late final SupportNotificationController _notifications;
  late final NotificationPlatform _platform;
  StreamSubscription<AuthState>? _auth;
  bool _admin = false;
  String? _account;
  String? _deliveryError;
  bool _enabling = false;
  bool _attempted = false;

  @override
  void initState() {
    super.initState();
    _platform = widget.notificationPlatform ?? NotificationPlatform();
    _notifications =
        SupportNotificationController(getIt<SupportTicketRepository>());
    _notifications.addListener(_changed);
    _notifications.onTickets = (tickets) {
      for (final ticket in tickets) {
        unawaited(_platform
            .show('Yêu cầu IT #${ticket.id}',
                '${ticket.hostname}: ${ticket.description}', ticket.id)
            .catchError((Object e) {
          if (mounted) {
            setState(() => _deliveryError =
                'Không phát được âm thanh hoặc thông báo hệ thống.');
          }
        }));
      }
    };
    WidgetsBinding.instance.addObserver(this);
    _platform.watchVisibility(_resume);
    final bloc = context.read<AuthBloc>();
    _auth = bloc.stream.listen(_session);
    // Other scaffold children may already be listening to the manager.
    scheduleMicrotask(() {
      if (mounted) _session(bloc.state);
    });
  }

  void _session(AuthState state) {
    final manager = getIt<SupportTicketManager>();
    final user = state is AuthAuthenticated ? state.userInfo : null;
    final account = user == null ? null : '${user.userId}:${user.userName}';
    if (_account != account) {
      manager.stop();
      _notifications.stop();
      _account = account;
    }
    _admin = user != null && (user.isAdmin || user.isSuperAdmin);
    if (user?.hasPermission(AppPermissions.supportManage) ?? false) {
      manager.start();
    } else {
      manager.stop();
    }
    if (_admin) {
      _notifications.start(account!);
    } else {
      _notifications.stop();
    }
    if (mounted) setState(() {});
  }

  void _changed() {
    getIt<SupportTicketManager>().updateOpenCount(_notifications.openCount);
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _resume();
  }

  void _resume() {
    _platform.refreshPermission();
    if (mounted) setState(() {});
    _notifications.poll();
  }

  String get _permissionSummary {
    final audio = _platform.enabled ? 'Đã bật âm thanh. ' : '';
    if (_platform.permitted) {
      return '$audio' 'Đã cấp quyền thông báo hệ thống.';
    }
    return '$audio${_platform.permission.summary} Bạn vẫn có thể xem yêu cầu trong mục Hỗ trợ.';
  }

  Future<void> _enableNotifications() async {
    if (_enabling) return;
    setState(() {
      _enabling = true;
      _attempted = true;
      _deliveryError = null;
    });
    // Do not await a dialog or any other work before invoking enable().
    await _platform.enable();
    if (!mounted) return;
    setState(() => _enabling = false);
    if (_platform.permission.needsGuidance) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Cấp quyền thông báo'),
          content: SingleChildScrollView(
              child: Text(
                  '${_platform.permission.guidance}\n\nBạn vẫn có thể xem yêu cầu trong mục Hỗ trợ khi chưa cấp quyền thông báo hệ thống.')),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Đóng')),
            TextButton(
                onPressed: () {
                  _resume();
                  Navigator.pop(dialogContext);
                },
                child: const Text('Kiểm tra lại')),
          ],
        ),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _auth?.cancel();
    _notifications.dispose();
    _platform.dispose();
    getIt<SupportTicketManager>().stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_admin) return const SizedBox.shrink();
    final colors = AppColors.of(context);
    final ticket = _notifications.pending.firstOrNull;
    return MenuAnchor(
      builder: (context, controller, child) => IconButton(
        tooltip: 'Âm thanh và thông báo IT',
        icon: Icon(
          _platform.enabled
              ? Icons.volume_up_rounded
              : Icons.volume_off_rounded,
          color: _platform.enabled ? colors.primary : colors.textSecondary,
          size: 20,
        ),
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
      ),
      menuChildren: [
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: min(480, MediaQuery.sizeOf(context).width - 24),
          ),
          child: Container(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
              border: Border.all(color: colors.border),
              boxShadow: AppDesignTokens.floatingShadow(colors.isDark),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Icon(Icons.notifications_active_outlined,
                          size: 18, color: colors.textSecondary),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(
                              'Yêu cầu đang chờ: ${_notifications.openCount}',
                              style: const TextStyle(
                                  fontFeatures: AppDesignTokens.tabular))),
                      TextButton(
                        onPressed: _enabling ||
                                (_platform.permitted && _platform.enabled)
                            ? null
                            : _enableNotifications,
                        child: Text(_enabling
                            ? 'Đang xin quyền…'
                            : _platform.permission.needsGuidance
                                ? 'Hướng dẫn'
                                : _platform.permitted
                                    ? (_platform.enabled
                                        ? 'Đã bật'
                                        : 'Bật âm thanh')
                                    : 'Bật thông báo'),
                      ),
                    ]),
                    if (_notifications.error != null)
                      Text(_notifications.error!,
                          style: TextStyle(color: colors.warning)),
                    if (_attempted ||
                        _platform.permitted ||
                        _platform.permission.needsGuidance)
                      Text(_permissionSummary,
                          style: Theme.of(context).textTheme.bodySmall),
                    if (_deliveryError != null)
                      Text(_deliveryError!,
                          style: Theme.of(context).textTheme.bodySmall),
                    if (ticket != null) ...[
                      const Divider(),
                      Text('Yêu cầu mới #${ticket.id} • ${ticket.hostname}',
                          style: const TextStyle(fontWeight: FontWeight.w500)),
                      Text(ticket.description,
                          maxLines: 3, overflow: TextOverflow.ellipsis),
                      Wrap(
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          children: [
                            Text('${_notifications.pending.length} thông báo',
                                style: const TextStyle(
                                    fontFeatures: AppDesignTokens.tabular)),
                            TextButton(
                                onPressed: _notifications.dismiss,
                                child: const Text('Bỏ qua')),
                            FilledButton(
                                onPressed: () {
                                  _notifications.dismiss();
                                  TicketDetailDialog.show(context, ticket);
                                },
                                child: const Text('Mở yêu cầu')),
                          ]),
                    ],
                  ]),
            ),
          ),
        ),
      ],
    );
  }
}

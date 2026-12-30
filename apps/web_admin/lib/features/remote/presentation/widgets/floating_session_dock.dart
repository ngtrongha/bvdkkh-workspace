import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../data/models/floating_session_model.dart';
import '../../data/services/floating_session_manager.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/bvdkkh_remote_connection.dart';
import '../bloc/remote_session_state.dart';
import 'quick_connect_dialog.dart';

/// Floating session dock pinned to the corner, always on top, displaying all active sessions.
class FloatingSessionDock extends StatelessWidget {
  const FloatingSessionDock({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return ListenableBuilder(
      listenable: getIt<FloatingSessionManager>(),
      builder: (context, _) {
        final manager = getIt<FloatingSessionManager>();
        final sessions = manager.sessions;

        if (sessions.isEmpty) {
          return const SizedBox.shrink();
        }

        final activeFocusedId = manager.activeFocusedSessionId;

        return Material(
          type: MaterialType.transparency,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 860),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
              border: Border.all(color: colors.border),
              boxShadow: AppDesignTokens.floatingShadow(colors.isDark),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Sessions Chips List
                Flexible(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final session in sessions) ...[
                          _buildSessionChip(
                            context,
                            session,
                            colors,
                            manager,
                            isFocused: session.sessionId == activeFocusedId,
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                ),

                const SizedBox(width: 4),
                Container(
                  height: 22,
                  width: 1,
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  color: colors.border,
                ),

                // Quick Connect button (+)
                Tooltip(
                  message: 'Kết nối thêm thiết bị khác...',
                  child: InkWell(
                    onTap: () => QuickConnectDialog.show(context),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: colors.surfaceDark,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: colors.border),
                      ),
                      child: Icon(Icons.add_rounded,
                          size: 15, color: colors.primary),
                    ),
                  ),
                ),
                const SizedBox(width: 4),

                // Minimize All
                Tooltip(
                  message: 'Thu nhỏ tất cả cửa sổ',
                  child: InkWell(
                    onTap: manager.minimizeAllSessions,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.all(6.0),
                      child: Icon(Icons.horizontal_rule_rounded,
                          size: 15, color: colors.textSecondary),
                    ),
                  ),
                ),
                const SizedBox(width: 2),

                // Close All
                Tooltip(
                  message: 'Đóng tất cả phiên',
                  child: InkWell(
                    onTap: manager.closeAllSessions,
                    borderRadius: BorderRadius.circular(8),
                    child: const Padding(
                      padding: EdgeInsets.all(6.0),
                      child: Icon(Icons.close_rounded,
                          size: 15, color: AppColors.danger),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSessionChip(
    BuildContext context,
    FloatingSessionModel session,
    AppColorPalette colors,
    FloatingSessionManager manager, {
    required bool isFocused,
  }) {
    final isMinimized = session.isMinimized;

    return StreamBuilder<RemoteSessionState>(
      stream: session.bloc.stream,
      initialData: session.bloc.state,
      builder: (context, snapshot) {
        final state = snapshot.data ?? session.bloc.state;
        final isConnected = state.status == ConnectionStatus.connected;
        final isConnecting =
            state.status == ConnectionStatus.connectingRendezvous ||
                state.status == ConnectionStatus.connectingRelay ||
                state.status == ConnectionStatus.handshaking ||
                state.status == ConnectionStatus.authenticating ||
                state.status == ConnectionStatus.reconnecting;

        final Color statusColor = isConnected
            ? AppColors.success
            : isConnecting
                ? AppColors.warning
                : colors.textMuted;

        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () {
              // Always restore and focus the selected window immediately
              manager.bringToFront(session.sessionId);
            },
            borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
            child: AnimatedContainer(
              duration: AppDesignTokens.fast,
              curve: AppDesignTokens.easeOut,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: isFocused
                    ? colors.surfaceContainerHigh
                    : isMinimized
                        ? colors.surfaceDark
                        : colors.surface,
                borderRadius:
                    BorderRadius.circular(AppDesignTokens.radiusControl),
                border: Border.all(
                  color: isFocused ? colors.primary : colors.border,
                  width: 1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Status Dot
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: statusColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),

                  // Hostname & Peer ID
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 130),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          (state.peerInfo != null &&
                                  state.peerInfo!.hostname.isNotEmpty)
                              ? state.peerInfo!.hostname
                              : session.displayName,
                          style: TextStyle(
                            color: isFocused
                                ? colors.textPrimary
                                : isMinimized
                                    ? colors.textSecondary
                                    : colors.textPrimary,
                            fontSize: 12,
                            fontWeight:
                                isFocused ? FontWeight.bold : FontWeight.w600,
                          ),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                        Text(
                          session.peerId,
                          style: TextStyle(
                            color: isFocused
                                ? colors.primary
                                : colors.textSecondary,
                            fontFamily: 'monospace',
                            fontSize: 10,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),

                  // Minimize / Restore Toggle Button
                  Tooltip(
                    message: isMinimized ? 'Hiện cửa sổ' : 'Thu nhỏ',
                    child: InkWell(
                      onTap: () {
                        if (isMinimized) {
                          manager.bringToFront(session.sessionId);
                        } else {
                          manager.minimizeSession(session.sessionId);
                        }
                      },
                      borderRadius: BorderRadius.circular(4),
                      child: Padding(
                        padding: const EdgeInsets.all(2.0),
                        child: Icon(
                          isMinimized
                              ? Icons.open_in_new_rounded
                              : Icons.remove_rounded,
                          size: 13,
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),

                  // Close Button
                  Tooltip(
                    message: 'Đóng phiên',
                    child: InkWell(
                      onTap: () => manager.closeSession(session.sessionId),
                      borderRadius: BorderRadius.circular(4),
                      child: const Padding(
                        padding: EdgeInsets.all(2.0),
                        child: Icon(
                          Icons.close_rounded,
                          size: 13,
                          color: AppColors.danger,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

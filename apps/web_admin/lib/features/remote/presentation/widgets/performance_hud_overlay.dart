import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/responsive_utils.dart';
import '../bloc/remote_session_bloc.dart';
import '../bloc/remote_session_event.dart';
import '../bloc/remote_session_state.dart';

class PerformanceHudOverlay extends StatefulWidget {
  const PerformanceHudOverlay({super.key});

  @override
  State<PerformanceHudOverlay> createState() => _PerformanceHudOverlayState();
}

class _PerformanceHudOverlayState extends State<PerformanceHudOverlay> {
  bool _isExpandedMobile = false;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isMobile = ResponsiveUtils.isMobile(context);

    return BlocBuilder<RemoteSessionBloc, RemoteSessionState>(
      builder: (context, state) {
        if (!state.isPerformanceHudActive) {
          return const SizedBox.shrink();
        }

        final ping = state.pingRtt;
        final pingColor = ping < 60
            ? colors.success
            : (ping < 150 ? colors.warning : colors.danger);

        if (isMobile && !_isExpandedMobile) {
          return Positioned(
            top: 8,
            right: 8,
            child: GestureDetector(
              onTap: () => setState(() => _isExpandedMobile = true),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius:
                      BorderRadius.circular(AppDesignTokens.radiusCard),
                  border: Border.all(color: colors.border),
                  boxShadow: AppDesignTokens.floatingShadow(colors.isDark),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: pingColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${ping}ms | ${state.currentFps} FPS',
                      style: AppDesignTokens.mono(
                        colors.textPrimary,
                        size: 11,
                        weight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.unfold_more_rounded,
                        size: 13, color: colors.textSecondary),
                  ],
                ),
              ),
            ),
          );
        }

        final display = state.peerInfo?.activeDisplay;
        final resStr = display != null
            ? '${display.width} x ${display.height}'
            : (state.currentFrame != null
                ? '${state.currentFrame!.width} x ${state.currentFrame!.height}'
                : '1920 x 1080');

        final quality =
            (state.options['image-quality'] as String? ?? 'balanced')
                .toUpperCase();
        final fps = state.options['custom-fps'] ?? 30;

        return Positioned(
          top: isMobile ? 8 : 12,
          right: isMobile ? 8 : 12,
          child: Container(
            width: isMobile ? (MediaQuery.sizeOf(context).width - 16) : 250,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
              border: Border.all(color: colors.border),
              boxShadow: AppDesignTokens.floatingShadow(colors.isDark),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.speed_rounded,
                            size: 16, color: colors.textSecondary),
                        const SizedBox(width: 6),
                        Text(
                          'Thông số phiên (HUD)',
                          style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                    InkWell(
                      onTap: () {
                        if (isMobile) {
                          setState(() => _isExpandedMobile = false);
                        } else {
                          context.read<RemoteSessionBloc>().add(
                              const RemoteSessionTogglePerformanceHud(false));
                        }
                      },
                      child: Icon(Icons.close_rounded,
                          size: 16, color: colors.textSecondary),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Divider(height: 1, color: colors.border.withValues(alpha: 0.6)),
                const SizedBox(height: 8),

                // Ping RTT
                _buildStatRow(
                  colors: colors,
                  label: 'Độ trễ (RTT):',
                  valueWidget: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                            color: pingColor, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        ping > 0 ? '$ping ms' : '< 10 ms',
                        style: AppDesignTokens.mono(
                          pingColor,
                          size: 12,
                          weight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),

                // Real-time Measured FPS
                _buildStatRow(
                  colors: colors,
                  label: 'FPS Thực tế:',
                  valueWidget: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: state.currentFps >= 24
                              ? colors.success
                              : (state.currentFps >= 15
                                  ? colors.warning
                                  : colors.danger),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${state.currentFps} FPS',
                        style: AppDesignTokens.mono(
                          state.currentFps >= 24
                              ? colors.success
                              : (state.currentFps >= 15
                                  ? colors.warning
                                  : colors.danger),
                          size: 12,
                          weight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),

                // Resolution
                _buildStatRow(
                  colors: colors,
                  label: 'Độ phân giải:',
                  value: resStr,
                ),
                const SizedBox(height: 6),

                // Quality & Target FPS
                _buildStatRow(
                  colors: colors,
                  label: 'Chất lượng / Mục tiêu:',
                  value: '$quality @ ${fps}fps',
                ),
                const SizedBox(height: 6),

                // Security & Relay
                _buildStatRow(
                  colors: colors,
                  label: 'Bảo mật (E2EE):',
                  value: state.isSecure ? 'Bật (NaCl X25519)' : 'Tắt',
                  valueColor:
                      state.isSecure ? colors.success : colors.textSecondary,
                ),
                const SizedBox(height: 6),

                // Admin Elevation
                _buildStatRow(
                  colors: colors,
                  label: 'Quyền hệ thống:',
                  value: state.isElevated
                      ? 'Administrator (UAC)'
                      : (state.isUacPromptActive
                          ? 'Đang chờ UAC'
                          : 'Standard User'),
                  valueColor: state.isElevated
                      ? colors.warning
                      : (state.isUacPromptActive
                          ? colors.primary
                          : colors.textSecondary),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildStatRow({
    required AppColorPalette colors,
    required String label,
    String? value,
    Widget? valueWidget,
    Color? valueColor,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(color: colors.textSecondary, fontSize: 11),
        ),
        valueWidget ??
            Text(
              value ?? '',
              style: AppDesignTokens.mono(
                valueColor ?? colors.textPrimary,
                size: 11,
                weight: FontWeight.w500,
              ),
            ),
      ],
    );
  }
}

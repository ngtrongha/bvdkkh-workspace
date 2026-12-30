import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/responsive_layouts.dart';
import '../../../../shared/widgets/responsive_page_header.dart';
import '../bloc/dashboard_bloc.dart';
import '../widgets/dashboard_charts.dart';
import '../widgets/stat_card.dart';

class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return BlocProvider(
      create: (context) =>
          DashboardBloc(getIt())..add(DashboardLoadRequested()),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SingleChildScrollView(
          padding: context.pagePadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ResponsivePageHeader(
                title: 'Tổng quan hệ thống',
                subtitle:
                    'Giám sát máy trạm, phiên điều khiển và dịch vụ nội viện',
                actions: [
                  BlocBuilder<DashboardBloc, DashboardState>(
                    builder: (context, state) {
                      return IconButton(
                        tooltip: 'Làm mới dữ liệu',
                        icon: Icon(
                          Icons.refresh_rounded,
                          size: 18,
                          color: colors.textSecondary,
                        ),
                        onPressed: () => context
                            .read<DashboardBloc>()
                            .add(DashboardLoadRequested()),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              BlocBuilder<DashboardBloc, DashboardState>(
                builder: (context, state) {
                  if (state is DashboardLoading) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(48),
                        child: CircularProgressIndicator(color: colors.primary),
                      ),
                    );
                  }

                  if (state is DashboardLoaded) {
                    final stats = state.stats;
                    final conn = state.connectivity;
                    final onlinePct = stats.totalDevices > 0
                        ? ((stats.onlineDevices * 100) / stats.totalDevices)
                            .round()
                        : 0;

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ResponsiveStatRow(
                          cards: [
                            StatCard(
                              title: 'Tổng thiết bị',
                              value: '${stats.totalDevices}',
                              icon: Icons.devices_rounded,
                              color: colors.primary,
                              index: 0,
                              subtitle: '${stats.onlineDevices} đang trực tuyến',
                            ),
                            StatCard(
                              title: 'Trực tuyến',
                              value: '${stats.onlineDevices}',
                              icon: Icons.wifi_tethering_rounded,
                              color: colors.success,
                              index: 1,
                              subtitle: '$onlinePct% tổng máy trạm',
                            ),
                            StatCard(
                              title: 'Tài khoản',
                              value: '${stats.totalUsers}',
                              icon: Icons.people_alt_rounded,
                              color: colors.textSecondary,
                              index: 2,
                              subtitle: 'Đang hoạt động trên cổng',
                            ),
                            StatCard(
                              title: 'Phiên hôm nay',
                              value: '${stats.todayAudits}',
                              icon: Icons.history_rounded,
                              color: colors.info,
                              index: 3,
                              subtitle: 'Ghi nhận trong ngày',
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),

                        // Quiet telemetry status strip (no shadows, flat 6px dots)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: colors.surface,
                            borderRadius: BorderRadius.circular(
                                AppDesignTokens.radiusCard),
                            border: Border.all(color: colors.border),
                          ),
                          child: Wrap(
                            spacing: 24,
                            runSpacing: 12,
                            alignment: WrapAlignment.spaceBetween,
                            children: [
                              _buildProbeStatus(
                                colors,
                                'ID Server',
                                ':21116',
                                conn.idServer.isOk,
                              ),
                              _buildProbeStatus(
                                colors,
                                'Relay Server',
                                ':21117',
                                conn.relayServer.isOk,
                              ),
                              _buildProbeStatus(
                                colors,
                                'API Server',
                                ':8080',
                                conn.apiServer.isOk,
                              ),
                              _buildProbeStatus(
                                colors,
                                'Public Key',
                                conn.key.isOk ? 'hợp lệ' : 'lỗi',
                                conn.key.isOk,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),

                        // Primary chart moment (2/3) + secondary WOL summary (1/3)
                        LayoutBuilder(
                          builder: (ctx, constraints) {
                            if (constraints.maxWidth >= 1000) {
                              return SizedBox(
                                height: 416,
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      flex: 2,
                                      child: SessionAnalyticsCard(
                                        data: state.sessionChart,
                                        recentSessions: state.recentSessions,
                                      ),
                                    ),
                                    const SizedBox(width: 16),
                                    Expanded(
                                      flex: 1,
                                      child: WolDashboardCard(
                                        wolStats: state.wolStats,
                                        onWakeTriggered: () {
                                          context
                                              .read<DashboardBloc>()
                                              .add(DashboardLoadRequested());
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }
                            return Column(
                              children: [
                                SizedBox(
                                  height: 400,
                                  child: SessionAnalyticsCard(
                                    data: state.sessionChart,
                                    recentSessions: state.recentSessions,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                SizedBox(
                                  height: 400,
                                  child: WolDashboardCard(
                                    wolStats: state.wolStats,
                                    onWakeTriggered: () {
                                      context
                                          .read<DashboardBloc>()
                                          .add(DashboardLoadRequested());
                                    },
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    );
                  }

                  return const SizedBox.shrink();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProbeStatus(
    AppColorPalette colors,
    String title,
    String meta,
    bool ok,
  ) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: ok ? colors.success : colors.danger,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          title,
          style: TextStyle(
            color: colors.textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          meta,
          style: AppDesignTokens.mono(
            colors.textMuted,
            size: 12,
            weight: FontWeight.w400,
          ),
        ),
      ],
    );
  }
}

import 'package:fl_chart/fl_chart.dart' as fc;
import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../devices/data/models/device_model.dart';
import '../../../devices/data/repositories/device_repository.dart';
import '../../data/models/dashboard_stat.dart';

// =============================================================================
// 1. SESSION ANALYTICS CARD (Primary Dashboard Chart Moment)
// =============================================================================

class SessionAnalyticsCard extends StatefulWidget {
  final LineChartData data;
  final List<RecentSessionItem> recentSessions;

  const SessionAnalyticsCard({
    super.key,
    required this.data,
    this.recentSessions = const [],
  });

  @override
  State<SessionAnalyticsCard> createState() => _SessionAnalyticsCardState();
}

class _SessionAnalyticsCardState extends State<SessionAnalyticsCard> {
  int _selectedTab = 0; // 0: Chart View, 1: Recent Sessions

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Thống kê phiên điều khiển',
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Tần suất kết nối hỗ trợ và truyền tệp trong 7 ngày',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHigh,
                  borderRadius:
                      BorderRadius.circular(AppDesignTokens.radiusControl),
                  border: Border.all(color: colors.border),
                ),
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    _buildTabButton(
                        0, 'Biểu đồ 7 ngày', Icons.show_chart_rounded, colors),
                    _buildTabButton(
                        1, 'Phiên gần đây', Icons.history_rounded, colors),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Quiet inline summary telemetry strip
          Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _buildInlineMetric(
                colors,
                label: 'Tổng phiên tuần',
                value: '${widget.data.totalSessions7d}',
                accent: true,
              ),
              _buildInlineMetric(
                colors,
                label: 'Truyền tệp tin',
                value: '${widget.data.totalFileTransfers7d}',
              ),
              _buildInlineMetric(
                colors,
                label: 'Thời lượng TB',
                value: widget.data.avgDurationSec > 0
                    ? '${widget.data.avgDurationSec ~/ 60} phút'
                    : '—',
              ),
            ],
          ),
          const SizedBox(height: 16),

          Expanded(
            child: _selectedTab == 0
                ? _buildChartView(colors)
                : _buildRecentSessionsView(colors),
          ),
        ],
      ),
    );
  }

  Widget _buildTabButton(
      int index, String title, IconData icon, AppColorPalette colors) {
    final isSelected = _selectedTab == index;
    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: () => setState(() => _selectedTab = index),
      child: AnimatedContainer(
        duration: AppDesignTokens.fast,
        curve: AppDesignTokens.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: isSelected ? colors.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(4),
          border: isSelected ? Border.all(color: colors.border) : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: isSelected ? colors.primary : colors.textMuted,
            ),
            const SizedBox(width: 6),
            Text(
              title,
              style: TextStyle(
                color: isSelected ? colors.textPrimary : colors.textSecondary,
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w500 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInlineMetric(
    AppColorPalette colors, {
    required String label,
    required String value,
    bool accent = false,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$label ',
          style: TextStyle(
            color: colors.textMuted,
            fontSize: 12,
            fontWeight: FontWeight.w400,
          ),
        ),
        Text(
          value,
          style: AppDesignTokens.mono(
            accent ? colors.primary : colors.textPrimary,
            size: 12,
            weight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  Widget _buildChartView(AppColorPalette colors) {
    if (widget.data.xAxis.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.query_stats_rounded, size: 32, color: colors.textMuted),
            const SizedBox(height: 8),
            Text(
              'Chưa có dữ liệu phiên điều khiển trong tuần',
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
            ),
          ],
        ),
      );
    }

    final List<fc.FlSpot> sessionSpots = [];
    final List<fc.FlSpot> fileSpots = [];

    double maxY = 5.0;
    for (int i = 0; i < widget.data.xAxis.length; i++) {
      final sessVal = i < widget.data.sessions.length
          ? widget.data.sessions[i].toDouble()
          : 0.0;
      final fileVal = i < widget.data.fileTransfers.length
          ? widget.data.fileTransfers[i].toDouble()
          : 0.0;

      sessionSpots.add(fc.FlSpot(i.toDouble(), sessVal));
      fileSpots.add(fc.FlSpot(i.toDouble(), fileVal));

      if (sessVal > maxY) maxY = sessVal;
      if (fileVal > maxY) maxY = fileVal;
    }
    maxY = (maxY * 1.25).ceilToDouble();

    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            _buildLegendItem('Phiên điều khiển', colors.primary, colors),
            const SizedBox(width: 16),
            _buildLegendItem('Truyền tệp tin', colors.info, colors),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: fc.LineChart(
            fc.LineChartData(
              minY: 0,
              maxY: maxY,
              lineTouchData: fc.LineTouchData(
                enabled: true,
                touchTooltipData: fc.LineTouchTooltipData(
                  getTooltipColor: (_) => colors.surfaceContainerHigh,
                  tooltipBorder: BorderSide(color: colors.border),
                  getTooltipItems: (touchedSpots) {
                    return touchedSpots.map((spot) {
                      final isSession = spot.barIndex == 0;
                      final title = isSession ? 'Điều khiển' : 'Truyền tệp';
                      return fc.LineTooltipItem(
                        '$title: ${spot.y.toInt()}',
                        AppDesignTokens.mono(
                          isSession ? colors.primary : colors.textPrimary,
                          size: 12,
                          weight: FontWeight.w500,
                        ),
                      );
                    }).toList();
                  },
                ),
              ),
              gridData: fc.FlGridData(
                show: true,
                drawVerticalLine: false,
                getDrawingHorizontalLine: (value) => fc.FlLine(
                  color: colors.border,
                  strokeWidth: 1,
                ),
              ),
              titlesData: fc.FlTitlesData(
                rightTitles: const fc.AxisTitles(
                    sideTitles: fc.SideTitles(showTitles: false)),
                topTitles: const fc.AxisTitles(
                    sideTitles: fc.SideTitles(showTitles: false)),
                bottomTitles: fc.AxisTitles(
                  sideTitles: fc.SideTitles(
                    showTitles: true,
                    reservedSize: 24,
                    interval: 1,
                    getTitlesWidget: (value, meta) {
                      final idx = value.toInt();
                      if (idx >= 0 && idx < widget.data.xAxis.length) {
                        final dateStr = widget.data.xAxis[idx];
                        final parts = dateStr.split('-');
                        final label = parts.length >= 3
                            ? '${parts[2]}/${parts[1]}'
                            : dateStr;
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            label,
                            style: AppDesignTokens.mono(
                              colors.textMuted,
                              size: 11,
                              weight: FontWeight.w400,
                            ),
                          ),
                        );
                      }
                      return const SizedBox.shrink();
                    },
                  ),
                ),
                leftTitles: fc.AxisTitles(
                  sideTitles: fc.SideTitles(
                    showTitles: true,
                    reservedSize: 28,
                    getTitlesWidget: (value, meta) {
                      if (value % 1 != 0) return const SizedBox.shrink();
                      return Text(
                        value.toInt().toString(),
                        style: AppDesignTokens.mono(
                          colors.textMuted,
                          size: 11,
                          weight: FontWeight.w400,
                        ),
                      );
                    },
                  ),
                ),
              ),
              borderData: fc.FlBorderData(show: false),
              lineBarsData: [
                fc.LineChartBarData(
                  spots: sessionSpots,
                  isCurved: true,
                  curveSmoothness: 0.35,
                  color: colors.primary,
                  barWidth: 2.5,
                  isStrokeCapRound: true,
                  dotData: const fc.FlDotData(show: false),
                  belowBarData: fc.BarAreaData(
                    show: true,
                    color: colors.primary.withValues(alpha: 0.08),
                  ),
                ),
                fc.LineChartBarData(
                  spots: fileSpots,
                  isCurved: true,
                  curveSmoothness: 0.35,
                  color: colors.info,
                  barWidth: 1.5,
                  isStrokeCapRound: true,
                  dotData: const fc.FlDotData(show: false),
                  belowBarData: fc.BarAreaData(show: false),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRecentSessionsView(AppColorPalette colors) {
    if (widget.recentSessions.isEmpty) {
      return Center(
        child: Text(
          'Chưa có phiên điều khiển gần đây',
          style: TextStyle(color: colors.textSecondary, fontSize: 13),
        ),
      );
    }

    return ListView.separated(
      itemCount: widget.recentSessions.length,
      separatorBuilder: (_, __) => Divider(
        color: colors.border,
        height: 1,
      ),
      itemBuilder: (context, index) {
        final item = widget.recentSessions[index];
        final isActive = item.status == 'active';

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: isActive ? colors.success : colors.textMuted,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            item.fromName.isNotEmpty
                                ? item.fromName
                                : item.fromId,
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Icon(
                          Icons.arrow_right_alt_rounded,
                          size: 14,
                          color: colors.textMuted,
                        ),
                        Flexible(
                          child: Text(
                            item.toName.isNotEmpty ? item.toName : item.toId,
                            style: TextStyle(
                              color: colors.primary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    Text(
                      item.createdAt,
                      style: AppDesignTokens.mono(
                        colors.textMuted,
                        size: 11,
                        weight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                item.durationFormatted,
                style: AppDesignTokens.mono(
                  colors.textSecondary,
                  size: 11,
                  weight: FontWeight.w400,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: isActive
                      ? colors.success.withValues(alpha: 0.12)
                      : colors.surfaceContainerHigh,
                  borderRadius:
                      BorderRadius.circular(AppDesignTokens.radiusTag),
                  border: Border.all(
                    color: isActive
                        ? colors.success.withValues(alpha: 0.3)
                        : colors.border,
                  ),
                ),
                child: Text(
                  isActive ? 'Đang chạy' : 'Xong',
                  style: TextStyle(
                    color: isActive ? colors.success : colors.textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLegendItem(String label, Color color, AppColorPalette colors) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 2,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(color: colors.textSecondary, fontSize: 12),
        ),
      ],
    );
  }
}

// =============================================================================
// 2. WOL DASHBOARD CARD (Secondary Narrow Operational Panel)
// =============================================================================

class WolDashboardCard extends StatelessWidget {
  final WolDashboardStat wolStats;
  final VoidCallback? onWakeTriggered;

  const WolDashboardCard({
    super.key,
    required this.wolStats,
    this.onWakeTriggered,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final rate = wolStats.successRate;
    final rateColor = rate >= 80
        ? colors.success
        : (rate >= 50 ? colors.warning : colors.danger);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Khởi động mạng (WOL)',
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Hiệu suất bật nguồn từ xa',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  minimumSize: const Size(0, 32),
                  foregroundColor: colors.textPrimary,
                  side: BorderSide(color: colors.border),
                  backgroundColor: colors.surfaceContainerHigh,
                  textStyle: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w500),
                  shape: RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.circular(AppDesignTokens.radiusControl),
                  ),
                ),
                icon: Icon(Icons.power_settings_new_rounded,
                    size: 14, color: colors.primary),
                label: const Text('Bật máy'),
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (ctx) => QuickWolDialog(
                      onSuccess: onWakeTriggered,
                    ),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Progress bar + crisp tabular success rate
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh,
              borderRadius:
                  BorderRadius.circular(AppDesignTokens.radiusControl),
              border: Border.all(color: colors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        'Tỷ lệ thành công',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${rate.toStringAsFixed(0)}%',
                      style: AppDesignTokens.mono(
                        colors.textPrimary,
                        size: 18,
                        weight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: wolStats.totalRequests > 0
                        ? (rate / 100).clamp(0.0, 1.0)
                        : 0.0,
                    minHeight: 6,
                    backgroundColor: colors.border,
                    color: rateColor,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _buildMiniStat('Hôm nay',
                          '${wolStats.todayRequests}', colors.textPrimary, colors),
                    ),
                    Expanded(
                      child: _buildMiniStat('Thành công',
                          '${wolStats.successCount}', colors.success, colors),
                    ),
                    Expanded(
                      child: _buildMiniStat('Chờ',
                          '${wolStats.pendingCount}', colors.warning, colors),
                    ),
                    Expanded(
                      child: _buildMiniStat(
                          'Lỗi', '${wolStats.failedCount}', colors.danger, colors),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Quiet relay coverage meta
          Row(
            children: [
              Icon(Icons.hub_rounded, size: 14, color: colors.textMuted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Relay: ${wolStats.activeRelays} agent · ${wolStats.coveredSubnets} VLAN',
                  style: AppDesignTokens.mono(
                    colors.textSecondary,
                    size: 11,
                    weight: FontWeight.w400,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Text(
            'Nhật ký đánh thức gần nhất',
            style: TextStyle(
              color: colors.textMuted,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),

          Expanded(
            child: wolStats.recentLogs.isEmpty
                ? Center(
                    child: Text(
                      'Chưa có lệnh WOL nào được phát',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colors.textMuted, fontSize: 12),
                    ),
                  )
                : ListView.separated(
                    itemCount: wolStats.recentLogs.length,
                    separatorBuilder: (_, __) => Divider(
                      color: colors.border,
                      height: 1,
                    ),
                    itemBuilder: (context, index) {
                      final item = wolStats.recentLogs[index];
                      final isSuccess =
                          item.bootStatus == 'success' || item.status == 'sent';
                      final isPending = item.bootStatus == 'pending' ||
                          item.status == 'queued';

                      final statusColor = isSuccess
                          ? colors.success
                          : (isPending ? colors.warning : colors.danger);
                      final statusText = isSuccess
                          ? 'Đã phát'
                          : (isPending ? 'Đang chờ' : 'Lỗi');

                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: statusColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.hostname.isNotEmpty
                                        ? item.hostname
                                        : item.deviceCode,
                                    style: TextStyle(
                                      color: colors.textPrimary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    '${item.relayHostname} · ${item.createdAt}',
                                    style: AppDesignTokens.mono(
                                      colors.textMuted,
                                      size: 11,
                                      weight: FontWeight.w400,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              statusText,
                              style: TextStyle(
                                color: statusColor,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildMiniStat(
      String label, String value, Color valColor, AppColorPalette colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: colors.textMuted, fontSize: 11),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: AppDesignTokens.mono(
            valColor,
            size: 13,
            weight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

// =============================================================================
// 3. QUICK WOL DIALOG
// =============================================================================

class QuickWolDialog extends StatefulWidget {
  final VoidCallback? onSuccess;

  const QuickWolDialog({super.key, this.onSuccess});

  @override
  State<QuickWolDialog> createState() => _QuickWolDialogState();
}

class _QuickWolDialogState extends State<QuickWolDialog> {
  final _idController = TextEditingController();
  bool _isLoading = false;
  bool _isFetchingList = true;
  List<DeviceModel> _offlineDevices = [];
  String _message = '';
  bool _isSuccess = false;

  @override
  void initState() {
    super.initState();
    _fetchOfflineDevices();
  }

  Future<void> _fetchOfflineDevices() async {
    try {
      final repo = getIt<DeviceRepository>();
      final result = await repo.getDevices(status: '0', size: 50);
      if (mounted) {
        setState(() {
          _offlineDevices = result.records;
          _isFetchingList = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isFetchingList = false);
    }
  }

  Future<void> _triggerWol(String deviceCode) async {
    final cleanId = deviceCode.trim().replaceAll(' ', '');
    if (cleanId.isEmpty) return;

    setState(() {
      _isLoading = true;
      _message = '';
    });

    try {
      final repo = getIt<DeviceRepository>();
      final res = await repo.wakeOnLan(cleanId);
      final bool success = res['success'] == true;
      final msg = res['message']?.toString() ??
          (success
              ? 'Đã phát gói tin Magic Packet thành công'
              : 'Khởi động thất bại');

      if (mounted) {
        setState(() {
          _isLoading = false;
          _isSuccess = success;
          _message = msg;
        });
        if (success) {
          widget.onSuccess?.call();
          Future.delayed(const Duration(seconds: 2), () {
            if (mounted) Navigator.of(context).pop();
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isSuccess = false;
          _message = e.toString();
        });
      }
    }
  }

  @override
  void dispose() {
    _idController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return Dialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusPanel),
        side: BorderSide(color: colors.border),
      ),
      child: Container(
        width: context.isCompact ? double.infinity : 480,
        constraints: BoxConstraints(
          maxHeight: context.isCompact
              ? MediaQuery.sizeOf(context).height * 0.94
              : double.infinity,
        ),
        padding: context.isCompact
            ? const EdgeInsets.all(16)
            : const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'Khởi động nhanh máy trạm (WOL)',
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded,
                      color: colors.textMuted, size: 18),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Nhập Mã thiết bị hoặc chọn máy đang ngoại tuyến để phát gói tin Magic Packet',
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _idController,
                    style: AppDesignTokens.mono(colors.textPrimary, size: 13),
                    decoration: const InputDecoration(
                      hintText: 'Nhập ID máy (VD: 398614993)',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed:
                      _isLoading ? null : () => _triggerWol(_idController.text),
                  icon: _isLoading
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.primaryButtonText,
                          ),
                        )
                      : const Icon(Icons.power_settings_new_rounded, size: 16),
                  label: const Text('Bật nguồn'),
                ),
              ],
            ),
            if (_message.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _isSuccess
                      ? colors.success.withValues(alpha: 0.1)
                      : colors.danger.withValues(alpha: 0.1),
                  borderRadius:
                      BorderRadius.circular(AppDesignTokens.radiusControl),
                  border: Border.all(
                    color: _isSuccess
                        ? colors.success.withValues(alpha: 0.3)
                        : colors.danger.withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      _isSuccess
                          ? Icons.check_circle_rounded
                          : Icons.error_outline_rounded,
                      size: 16,
                      color: _isSuccess ? colors.success : colors.danger,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _message,
                        style: TextStyle(
                          color: _isSuccess ? colors.success : colors.danger,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            Text(
              'Máy trạm đang ngoại tuyến gần đây',
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              height: 180,
              decoration: BoxDecoration(
                color: colors.surfaceContainerHigh,
                borderRadius:
                    BorderRadius.circular(AppDesignTokens.radiusControl),
                border: Border.all(color: colors.border),
              ),
              child: _isFetchingList
                  ? const Center(
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : _offlineDevices.isEmpty
                      ? Center(
                          child: Text(
                            'Không có máy trạm ngoại tuyến',
                            style: TextStyle(
                                color: colors.textMuted, fontSize: 12),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(8),
                          itemCount: _offlineDevices.length,
                          separatorBuilder: (_, __) =>
                              Divider(color: colors.border, height: 1),
                          itemBuilder: (context, idx) {
                            final dev = _offlineDevices[idx];
                            final name = dev.hostname.isNotEmpty
                                ? dev.hostname
                                : dev.username;

                            return ListTile(
                              dense: true,
                              visualDensity: VisualDensity.compact,
                              title: Text(
                                name.isNotEmpty ? name : dev.deviceCode,
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              subtitle: Text(
                                'ID: ${dev.deviceCode}',
                                style: AppDesignTokens.mono(
                                  colors.textMuted,
                                  size: 11,
                                  weight: FontWeight.w400,
                                ),
                              ),
                              trailing: IconButton(
                                icon: Icon(Icons.power_settings_new_rounded,
                                    color: colors.primary, size: 18),
                                tooltip: 'Phát lệnh WOL',
                                onPressed: () => _triggerWol(dev.deviceCode),
                              ),
                              onTap: () {
                                _idController.text = dev.deviceCode;
                              },
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// BACKWARD COMPATIBILITY ALIASES
// =============================================================================

class DashboardLineChart extends StatelessWidget {
  final LineChartData data;
  const DashboardLineChart({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    return SessionAnalyticsCard(data: data);
  }
}

class DashboardPieChart extends StatelessWidget {
  final List<PieChartItem> items;
  const DashboardPieChart({super.key, required this.items});

  @override
  Widget build(BuildContext context) {
    return WolDashboardCard(
      wolStats: const WolDashboardStat(
        totalRequests: 0,
        todayRequests: 0,
        successCount: 0,
        failedCount: 0,
        pendingCount: 0,
        successRate: 0.0,
        activeRelays: 0,
        coveredSubnets: 0,
        recentLogs: [],
      ),
    );
  }
}

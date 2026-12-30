import 'dart:async';
import 'package:davi/davi.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/app_dropdown.dart';
import '../../../../shared/widgets/app_table.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/online_pulse_badge.dart';
import '../../../../shared/widgets/os_icon.dart';
import '../../data/models/job_detail_model.dart';
import '../../data/repositories/deployment_repository.dart';
import 'job_log_dialog.dart';

class JobDetailDialog extends StatefulWidget {
  final int jobId;
  final String jobName;
  final VoidCallback? onJobUpdated;

  const JobDetailDialog({
    super.key,
    required this.jobId,
    required this.jobName,
    this.onJobUpdated,
  });

  static Future<void> show(
    BuildContext context, {
    required int jobId,
    required String jobName,
    VoidCallback? onJobUpdated,
  }) {
    return showDialog(
      context: context,
      builder: (ctx) => JobDetailDialog(
        jobId: jobId,
        jobName: jobName,
        onJobUpdated: onJobUpdated,
      ),
    );
  }

  @override
  State<JobDetailDialog> createState() => _JobDetailDialogState();
}

class _JobDetailDialogState extends State<JobDetailDialog> {
  JobDetailModel? _detail;
  bool _isLoading = true;
  bool _isActionRunning = false;
  bool _autoRefresh = true;
  Timer? _refreshTimer;
  String _searchFilter = '';
  String _selectedStatusFilter = 'all';

  @override
  void initState() {
    super.initState();
    _loadDetail();
    _startTimer();
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  void _startTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (_autoRefresh && mounted && !_isLoading && !_isActionRunning) {
        _silentReload();
      }
    });
  }

  Future<void> _loadDetail() async {
    setState(() => _isLoading = true);
    try {
      final res =
          await getIt<DeploymentRepository>().getJobDetail(widget.jobId);
      if (mounted) {
        setState(() {
          _detail = res;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        AppToast.error(
          context,
          title: 'Lỗi tải chi tiết tác vụ',
          description: e.toString(),
        );
      }
    }
  }

  Future<void> _silentReload() async {
    try {
      final res =
          await getIt<DeploymentRepository>().getJobDetail(widget.jobId);
      if (mounted) {
        setState(() => _detail = res);
        widget.onJobUpdated?.call();
      }
    } catch (_) {}
  }

  Future<void> _cancelJob() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xác nhận Hủy tác vụ'),
        content: const Text(
            'Bạn có chắc chắn muốn hủy tác vụ này? Các máy trạm chưa nhận hoặc đang xử lý sẽ bị dừng lại.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Không'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.of(ctx).danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Hủy tác vụ'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() => _isActionRunning = true);
    try {
      final ok = await getIt<DeploymentRepository>().cancelJob(widget.jobId);
      if (!mounted) return;
      if (ok) {
        AppToast.success(context,
            title: 'Thành công', description: 'Đã phát lệnh hủy tác vụ.');
        widget.onJobUpdated?.call();
        _loadDetail();
      } else {
        AppToast.error(context, title: 'Không thể hủy tác vụ');
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, title: 'Lỗi', description: e.toString());
      }
    } finally {
      if (mounted) setState(() => _isActionRunning = false);
    }
  }

  Future<void> _retryJob() async {
    setState(() => _isActionRunning = true);
    try {
      final ok = await getIt<DeploymentRepository>().retryJob(widget.jobId);
      if (!mounted) return;
      if (ok) {
        AppToast.success(
          context,
          title: 'Đã lên lịch thử lại',
          description:
              'Đang gửi lại lệnh cài đặt cho các máy trạm lỗi hoặc đã hủy.',
        );
        widget.onJobUpdated?.call();
        _loadDetail();
      } else {
        AppToast.error(context, title: 'Không thể thử lại tác vụ');
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, title: 'Lỗi', description: e.toString());
      }
    } finally {
      if (mounted) setState(() => _isActionRunning = false);
    }
  }

  Future<void> _retryDevice(String deviceId, String hostname) async {
    setState(() => _isActionRunning = true);
    try {
      final ok = await getIt<DeploymentRepository>()
          .retryDevice(widget.jobId, deviceId);
      if (!mounted) return;
      if (ok) {
        AppToast.success(
          context,
          title: 'Đã gửi lại lệnh',
          description:
              'Đã lên lịch chạy lại trên máy ${hostname.isNotEmpty ? hostname : deviceId}.',
        );
        widget.onJobUpdated?.call();
        _loadDetail();
      } else {
        AppToast.error(context, title: 'Không thể chạy lại máy này');
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, title: 'Lỗi', description: e.toString());
      }
    } finally {
      if (mounted) setState(() => _isActionRunning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final detail = _detail;

    return Dialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.border),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040, maxHeight: 780),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: _isLoading && detail == null
              ? SizedBox(
                  height: 350,
                  child: Center(
                    child: CircularProgressIndicator(color: colors.primary),
                  ),
                )
              : detail == null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.error_outline_rounded,
                              color: colors.danger, size: 48),
                          const SizedBox(height: 12),
                          Text('Không thể tải dữ liệu tác vụ',
                              style: TextStyle(color: colors.textPrimary)),
                          const SizedBox(height: 12),
                          ElevatedButton(
                            onPressed: _loadDetail,
                            child: const Text('Thử lại'),
                          ),
                        ],
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Header
                        _buildHeader(colors, detail),
                        const SizedBox(height: 16),
                        Divider(color: colors.border, height: 1),
                        const SizedBox(height: 14),

                        // Progress bar & KPI stats
                        _buildProgressSection(colors, detail),
                        const SizedBox(height: 14),

                        // Filter & Actions toolbar
                        _buildToolbar(colors, detail),
                        const SizedBox(height: 12),

                        // Target Devices Table
                        Expanded(
                          child: _buildTargetsTable(colors, detail),
                        ),
                      ],
                    ),
        ),
      ),
    );
  }

  Widget _buildHeader(AppColorPalette colors, JobDetailModel detail) {
    final job = detail.job;
    final pkg = detail.package;

    return Row(
      children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: colors.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(Icons.rocket_launch_rounded,
              color: colors.primary, size: 24),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      job.name.isNotEmpty ? job.name : widget.jobName,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 10),
                  _buildStatusBadge(colors, job.status),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Gói: ${pkg != null ? '${pkg.name} (v${pkg.version})' : job.packageName} • '
                'Tạo lúc: ${job.createdAt} • '
                'Khởi động lại: ${job.rebootPolicy == 'reboot' ? 'Bắt buộc' : (job.rebootPolicy == 'need_reboot' ? 'Nếu cần' : 'Không')} • '
                'Timeout: ${job.timeoutSeconds}s',
                style: TextStyle(color: colors.textSecondary, fontSize: 12),
              ),
            ],
          ),
        ),
        IconButton(
          icon: Icon(Icons.close_rounded, color: colors.textSecondary),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  Widget _buildStatusBadge(AppColorPalette colors, String status) {
    Color badgeColor;
    String label;
    bool isPulsing = false;

    switch (status) {
      case 'running':
        badgeColor = colors.info;
        label = 'Đang thực hiện';
        isPulsing = true;
        break;
      case 'completed':
        badgeColor = colors.success;
        label = 'Hoàn thành';
        break;
      case 'failed':
        badgeColor = colors.danger;
        label = 'Thất bại';
        break;
      case 'cancelled':
        badgeColor = colors.warning;
        label = 'Đã hủy';
        break;
      case 'pending':
      default:
        badgeColor = colors.warning;
        label = 'Chờ xử lý';
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: badgeColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusTag),
        border: Border.all(color: badgeColor.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isPulsing) ...[
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: badgeColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: TextStyle(
              color: badgeColor,
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProgressSection(AppColorPalette colors, JobDetailModel detail) {
    final total = detail.totalCount;
    final success = detail.successCount;
    final running = detail.runningCount;
    final failed = detail.failedCount;
    final pending = detail.pendingCount;

    final percent = total > 0 ? ((success / total) * 100).round() : 0;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surfaceDark,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Tiến độ triển khai: $success/$total máy hoàn tất ($percent%)',
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (_isActionRunning)
                Row(
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: colors.primary),
                    ),
                    const SizedBox(width: 8),
                    Text('Đang xử lý lệnh...',
                        style: TextStyle(
                            color: colors.textSecondary, fontSize: 12)),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 10),

          // Multi-segment progress bar
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 8,
              child: total == 0
                  ? LinearProgressIndicator(
                      value: 0,
                      backgroundColor: colors.border,
                    )
                  : Row(
                      children: [
                        if (success > 0)
                          Expanded(
                            flex: success,
                            child: Container(color: colors.success),
                          ),
                        if (running > 0)
                          Expanded(
                            flex: running,
                            child: Container(color: colors.info),
                          ),
                        if (failed > 0)
                          Expanded(
                            flex: failed,
                            child: Container(color: colors.danger),
                          ),
                        if (pending > 0)
                          Expanded(
                            flex: pending,
                            child: Container(
                                color: colors.textMuted.withValues(alpha: 0.3)),
                          ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 12),

          // KPI boxes
          Row(
            children: [
              _buildKpiCard(colors, 'Tổng máy', total.toString(),
                  Icons.devices_rounded, colors.textPrimary, 'all'),
              const SizedBox(width: 10),
              _buildKpiCard(colors, 'Thành công', success.toString(),
                  Icons.check_circle_rounded, colors.success, 'success'),
              const SizedBox(width: 10),
              _buildKpiCard(colors, 'Đang cài đặt', running.toString(),
                  Icons.autorenew_rounded, colors.info, 'running'),
              const SizedBox(width: 8),
              _buildKpiCard(colors, 'Lỗi / Thất bại', failed.toString(),
                  Icons.cancel_rounded, colors.danger, 'failed'),
              const SizedBox(width: 8),
              _buildKpiCard(colors, 'Chờ xử lý', pending.toString(),
                  Icons.schedule_rounded, colors.warning, 'pending'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildKpiCard(AppColorPalette colors, String label, String value,
      IconData icon, Color color, String filterKey) {
    final isSelected = _selectedStatusFilter == filterKey;
    return Expanded(
      child: Tooltip(
        message: 'Lọc danh sách theo: $label',
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            setState(() {
              _selectedStatusFilter = isSelected ? 'all' : filterKey;
            });
          },
          child: AnimatedContainer(
            duration: AppDesignTokens.medium,
            curve: AppDesignTokens.easeOut,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color:
                  isSelected ? color.withValues(alpha: 0.12) : colors.surface,
              borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
              border: Border.all(
                color: isSelected ? color : colors.border,
                width: 1,
              ),
            ),
            child: Row(
              children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          color: isSelected ? color : colors.textMuted,
                          fontSize: 11,
                          fontWeight:
                              isSelected ? FontWeight.w500 : FontWeight.normal,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        value,
                        style: TextStyle(
                          color: color,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          fontFeatures: AppDesignTokens.tabular,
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

  Widget _buildToolbar(AppColorPalette colors, JobDetailModel detail) {
    final job = detail.job;
    final canCancel = job.isRunning || job.isPending;
    final canRetry = detail.failedCount > 0 || job.isCancelled;

    return Row(
      children: [
        // Search filter
        Expanded(
          child: TextField(
            style: TextStyle(color: colors.textPrimary, fontSize: 13),
            decoration: InputDecoration(
              hintText: 'Tìm theo Mã thiết bị, Hostname...',
              hintStyle: TextStyle(color: colors.textMuted, fontSize: 12),
              prefixIcon: Icon(Icons.search_rounded,
                  size: 16, color: colors.textSecondary),
              filled: true,
              fillColor: colors.surfaceDark,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: colors.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: colors.border),
              ),
            ),
            onChanged: (val) => setState(() => _searchFilter = val.trim()),
          ),
        ),
        const SizedBox(width: 10),

        // Status filter dropdown
        AppDropdown<AppDropdownItem<String>>(
          key: ValueKey((
            _selectedStatusFilter,
            detail.totalCount,
            detail.successCount,
            detail.failedCount,
            detail.runningCount,
            detail.pendingCount,
            detail.cancelledCount
          )),
          width: 250,
          initialItem: AppDropdownItem(
              value: _selectedStatusFilter,
              label: {
                'all': 'Tất cả trạng thái (${detail.totalCount})',
                'success': 'Thành công (${detail.successCount})',
                'running': 'Đang cài đặt (${detail.runningCount})',
                'failed': 'Lỗi / Thất bại (${detail.failedCount})',
                'pending': 'Chờ xử lý (${detail.pendingCount})',
                'cancelled': 'Đã hủy (${detail.cancelledCount})'
              }[_selectedStatusFilter]!),
          items: [
            AppDropdownItem(
                value: 'all',
                label: 'Tất cả trạng thái (${detail.totalCount})'),
            AppDropdownItem(
                value: 'success',
                label: 'Thành công (${detail.successCount})',
                icon: Icons.circle,
                iconColor: colors.success),
            AppDropdownItem(
                value: 'running',
                label: 'Đang cài đặt (${detail.runningCount})',
                icon: Icons.circle,
                iconColor: colors.info),
            AppDropdownItem(
                value: 'failed',
                label: 'Lỗi / Thất bại (${detail.failedCount})',
                icon: Icons.circle,
                iconColor: colors.danger),
            AppDropdownItem(
                value: 'pending',
                label: 'Chờ xử lý (${detail.pendingCount})',
                icon: Icons.circle,
                iconColor: colors.warning),
            AppDropdownItem(
                value: 'cancelled',
                label: 'Đã hủy (${detail.cancelledCount})',
                icon: Icons.circle,
                iconColor: colors.textMuted)
          ],
          onChanged: (item) {
            if (item != null) {
              setState(() => _selectedStatusFilter = item.value);
            }
          },
        ),
        if (_selectedStatusFilter != 'all') ...[
          const SizedBox(width: 4),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 16),
            tooltip: 'Xóa lọc trạng thái',
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() => _selectedStatusFilter = 'all'),
          ),
        ],
        const SizedBox(width: 8),

        // Auto refresh toggle
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() => _autoRefresh = !_autoRefresh),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: _autoRefresh
                  ? colors.primary.withValues(alpha: 0.1)
                  : colors.surfaceDark,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  color: _autoRefresh
                      ? colors.primary.withValues(alpha: 0.4)
                      : colors.border),
            ),
            child: Row(
              children: [
                Icon(
                  _autoRefresh
                      ? Icons.autorenew_rounded
                      : Icons.pause_circle_outline_rounded,
                  size: 16,
                  color: _autoRefresh ? colors.primary : colors.textMuted,
                ),
                const SizedBox(width: 6),
                Text(
                  _autoRefresh ? 'Live (4s)' : 'Tự cập nhật: Tắt',
                  style: TextStyle(
                    color: _autoRefresh ? colors.primary : colors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),

        IconButton(
          icon: Icon(Icons.refresh_rounded, color: colors.textSecondary),
          tooltip: 'Làm mới ngay',
          onPressed: _loadDetail,
        ),
        const SizedBox(width: 8),

        // Action: Retry All Failed
        if (canRetry)
          ElevatedButton.icon(
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('Thử lại máy lỗi'),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.warning,
              foregroundColor: Colors.black87,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: _isActionRunning ? null : _retryJob,
          ),

        // Action: Cancel Job
        if (canCancel) ...[
          const SizedBox(width: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.cancel_outlined, size: 16),
            label: const Text('Hủy tác vụ'),
            style: OutlinedButton.styleFrom(
              foregroundColor: colors.danger,
              side: BorderSide(color: colors.danger.withValues(alpha: 0.5)),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: _isActionRunning ? null : _cancelJob,
          ),
        ],
      ],
    );
  }

  DaviModel<JobTargetDetailModel> _buildTargetsDaviModel(AppColorPalette colors,
      List<JobTargetDetailModel> filtered, JobDetailModel detail) {
    return DaviModel<JobTargetDetailModel>(
      rows: filtered,
      columns: [
        DaviColumn<JobTargetDetailModel>(
          id: 'device',
          name: 'Thiết bị (Hostname / ID)',
          grow: 2,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.hostname.compareTo(b.hostname),
          cellWidget: (params) {
            final target = params.data;
            return Row(
              children: [
                OnlinePulseBadge(isOnline: target.isOnline),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        target.hostname.isNotEmpty
                            ? target.hostname
                            : 'Máy ${target.deviceId}',
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        target.deviceId,
                        style: TextStyle(
                          color: colors.primary,
                          fontFamily: 'monospace',
                          fontSize: 11,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        DaviColumn<JobTargetDetailModel>(
          id: 'os',
          name: 'Hệ điều hành',
          width: 140,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.displayOs.compareTo(b.displayOs),
          cellWidget: (params) {
            final target = params.data;
            return Row(
              children: [
                OsIcon(os: target.os, size: 16),
                const SizedBox(width: 6),
                Expanded(
                  child: Tooltip(
                    message:
                        target.os.isNotEmpty ? target.os : target.displayOs,
                    child: Text(
                      target.displayOs,
                      style:
                          TextStyle(color: colors.textSecondary, fontSize: 12),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        DaviColumn<JobTargetDetailModel>(
          id: 'status',
          name: 'Trạng thái triển khai',
          grow: 2,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.status.compareTo(b.status),
          cellWidget: (params) {
            final target = params.data;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color:
                            target.statusColor(context).withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        target.statusLabel,
                        style: TextStyle(
                          color: target.statusColor(context),
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (target.exitCode != null) ...[
                      const SizedBox(width: 6),
                      Text(
                        'Code ${target.exitCode}',
                        style: TextStyle(
                          color: colors.textMuted,
                          fontSize: 10,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ],
                ),
                if (target.message.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    target.message,
                    style: TextStyle(
                      color: target.isFailed ? colors.danger : colors.textMuted,
                      fontSize: 11,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            );
          },
        ),
        DaviColumn<JobTargetDetailModel>(
          id: 'duration',
          name: 'Thời lượng',
          width: 110,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.duration.compareTo(b.duration),
          cellWidget: (params) {
            final target = params.data;
            return Text(
              target.duration.isNotEmpty ? target.duration : '—',
              style: TextStyle(color: colors.textSecondary, fontSize: 12),
              overflow: TextOverflow.ellipsis,
            );
          },
        ),
        DaviColumn<JobTargetDetailModel>(
          id: 'actions',
          name: 'Thao tác',
          width: 120,
          sortable: false,
          cellWidget: (params) {
            final target = params.data;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: Icon(Icons.terminal_rounded,
                      size: 18, color: colors.primary),
                  tooltip: 'Xem Console Log',
                  onPressed: () {
                    JobLogDialog.show(
                      context,
                      target: target,
                      jobName: detail.job.name,
                    );
                  },
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(),
                ),
                if (target.isFailed || target.isCancelled) ...[
                  const SizedBox(width: 4),
                  IconButton(
                    icon: Icon(Icons.refresh_rounded,
                        size: 18, color: colors.warning),
                    tooltip: 'Thử lại máy này',
                    onPressed: _isActionRunning
                        ? null
                        : () => _retryDevice(target.deviceId, target.hostname),
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.all(4),
                    constraints: const BoxConstraints(),
                  ),
                ],
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildTargetsTable(AppColorPalette colors, JobDetailModel detail) {
    final filtered = detail.targets.where((t) {
      // Filter by status
      if (_selectedStatusFilter != 'all') {
        if (_selectedStatusFilter == 'success' && !t.isSuccess) {
          return false;
        }
        if (_selectedStatusFilter == 'running' && !t.isRunning) {
          return false;
        }
        if (_selectedStatusFilter == 'failed' && !t.isFailed) {
          return false;
        }
        if (_selectedStatusFilter == 'pending' && !t.isPending) {
          return false;
        }
        if (_selectedStatusFilter == 'cancelled' && !t.isCancelled) {
          return false;
        }
      }

      if (_searchFilter.isEmpty) return true;
      final q = _searchFilter.toLowerCase();
      return t.deviceId.toLowerCase().contains(q) ||
          t.hostname.toLowerCase().contains(q) ||
          t.username.toLowerCase().contains(q) ||
          t.displayOs.toLowerCase().contains(q) ||
          t.os.toLowerCase().contains(q);
    }).toList();

    if (filtered.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.devices_other_rounded,
                size: 40, color: colors.textMuted),
            const SizedBox(height: 8),
            Text(
              detail.targets.isEmpty
                  ? 'Chưa có máy trạm nào được ghi nhận cho tác vụ này.'
                  : _selectedStatusFilter != 'all'
                      ? 'Không tìm thấy máy trạm nào ở trạng thái đã lọc.'
                      : 'Không tìm thấy máy trạm phù hợp từ khóa.',
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
            ),
            if (_selectedStatusFilter != 'all' || _searchFilter.isNotEmpty) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.filter_alt_off_rounded, size: 14),
                label: const Text('Bỏ bộ lọc'),
                onPressed: () {
                  setState(() {
                    _selectedStatusFilter = 'all';
                    _searchFilter = '';
                  });
                },
              ),
            ],
          ],
        ),
      );
    }

    return AppTable(
        child: Davi<JobTargetDetailModel>(
      _buildTargetsDaviModel(colors, filtered, detail),
    ));
  }
}

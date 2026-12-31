import 'dart:async';
import 'package:davi/davi.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/app_dropdown.dart';
import '../../../../shared/widgets/app_table.dart';
import '../../../../core/utils/app_toast.dart';
import '../../data/models/job_model.dart';
import '../../data/repositories/deployment_repository.dart';
import '../widgets/create_job_dialog.dart';
import '../widgets/job_detail_dialog.dart';
import '../../../../shared/widgets/responsive_page_header.dart';
import '../../../../shared/widgets/responsive_layouts.dart';
import '../../../../shared/widgets/sliver_adaptive_body.dart';

class JobsPage extends StatefulWidget {
  const JobsPage({super.key});

  @override
  State<JobsPage> createState() => _JobsPageState();
}

class _JobsPageState extends State<JobsPage> {
  List<JobModel> _jobs = [];
  DaviModel<JobModel>? _tableModel;
  bool _isLoading = true;
  bool _autoRefresh = true;
  Timer? _refreshTimer;
  String _searchQuery = '';
  String _selectedStatusFilter =
      'all'; // all, running, completed, failed, cancelled

  @override
  void initState() {
    super.initState();
    _loadJobs();
    _startAutoRefreshTimer();
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _tableModel?.dispose();
    super.dispose();
  }

  void _startAutoRefreshTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_autoRefresh && mounted && !_isLoading) {
        final hasActiveJobs = _jobs.any((j) => j.isRunning || j.isPending);
        if (hasActiveJobs) {
          _loadJobs(silent: true);
        }
      }
    });
  }

  void _loadJobs({bool silent = false}) async {
    if (!silent) setState(() => _isLoading = true);
    try {
      final res = await getIt<DeploymentRepository>().getJobs(size: 100);
      if (mounted) {
        setState(() {
          _jobs = res.records;
          _tableModel?.replaceRows(_filteredJobs);
        });
      }
    } catch (_) {
    } finally {
      if (mounted && !silent) setState(() => _isLoading = false);
    }
  }

  Future<void> _cancelJob(JobModel job) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xác nhận Hủy tác vụ'),
        content: Text('Bạn có chắc chắn muốn hủy tác vụ "${job.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Không'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child:
                const Text('Hủy tác vụ', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      final ok = await getIt<DeploymentRepository>().cancelJob(job.id);
      if (!mounted) return;
      if (ok) {
        AppToast.success(context,
            title: 'Thành công', description: 'Đã hủy tác vụ.');
        _loadJobs();
      } else {
        AppToast.error(context, title: 'Không thể hủy tác vụ');
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, title: 'Lỗi', description: e.toString());
      }
    }
  }

  Future<void> _retryJob(JobModel job) async {
    try {
      final ok = await getIt<DeploymentRepository>().retryJob(job.id);
      if (!mounted) return;
      if (ok) {
        AppToast.success(context,
            title: 'Thành công',
            description: 'Đã phát lệnh chạy lại tác vụ "${job.name}".');
        _loadJobs();
      } else {
        AppToast.error(context, title: 'Không thể thử lại tác vụ');
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, title: 'Lỗi', description: e.toString());
      }
    }
  }

  Future<void> _deleteJob(JobModel job) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xác nhận Xóa tác vụ'),
        content: Text(
            'Bạn có chắc chắn muốn xóa tác vụ "${job.name}"? Toàn bộ lịch sử kết quả và nhật ký liên quan sẽ bị xóa vĩnh viễn.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Hủy'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Xóa', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      final ok = await getIt<DeploymentRepository>().deleteJob(job.id);
      if (!mounted) return;
      if (ok) {
        AppToast.success(context,
            title: 'Đã xóa', description: 'Tác vụ đã được xóa thành công.');
        _loadJobs();
      } else {
        AppToast.error(context, title: 'Không thể xóa tác vụ');
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, title: 'Lỗi', description: e.toString());
      }
    }
  }

  void _filter({String? status, String? search}) {
    setState(() {
      _selectedStatusFilter = status ?? _selectedStatusFilter;
      _searchQuery = search ?? _searchQuery;
      _tableModel?.replaceRows(_filteredJobs);
    });
  }

  List<JobModel> get _filteredJobs {
    return _jobs.where((job) {
      // Filter by status
      if (_selectedStatusFilter != 'all') {
        if (_selectedStatusFilter == 'pending') {
          if (!job.isPending) return false;
        } else if (_selectedStatusFilter == 'running') {
          if (!job.isRunning) return false;
        } else if (_selectedStatusFilter == 'completed') {
          if (!job.isCompleted) return false;
        } else if (_selectedStatusFilter == 'failed') {
          if (!job.hasErrors) return false;
        } else if (_selectedStatusFilter == 'cancelled') {
          if (!job.isCancelled) return false;
        }
      }

      // Filter by search query
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        final matchName = job.name.toLowerCase().contains(q);
        final matchPkg = job.packageName.toLowerCase().contains(q);
        final matchTarget = job.targetType.toLowerCase().contains(q);
        if (!matchName && !matchPkg && !matchTarget) return false;
      }

      return true;
    }).toList();
  }

  Widget _buildHeader(AppColorPalette colors) {
    return ResponsivePageHeader(
      title: 'Lập lịch Cài đặt Tự động (Jobs)',
      subtitle:
          'Tiến độ cài đặt phần mềm và chạy script trên các máy trạm theo lô thời gian thực',
      leadingIcon: Icons.schedule_rounded,
      actions: [
        // Auto-refresh badge button
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() => _autoRefresh = !_autoRefresh),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
                  _autoRefresh ? 'Live (5s)' : 'Tự cập nhật: Tắt',
                  style: TextStyle(
                      color:
                          _autoRefresh ? colors.primary : colors.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          icon: Icon(Icons.refresh_rounded, color: colors.textSecondary),
          tooltip: 'Làm mới',
          onPressed: () => _loadJobs(),
        ),
        const SizedBox(width: 8),
        ElevatedButton.icon(
          icon: const Icon(Icons.add_task_rounded, size: 18),
          label: const Text('Tạo tác vụ mới'),
          style: ElevatedButton.styleFrom(
            backgroundColor: colors.primary,
            foregroundColor: colors.primaryButtonText,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          onPressed: () async {
            final created = await showDialog<bool>(
              context: context,
              builder: (_) => const CreateJobDialog(),
            );
            if (created == true) {
              _loadJobs();
            }
          },
        ),
      ],
    );
  }

  Widget _buildKpis(
    AppColorPalette colors,
    int totalCount,
    int pendingCount,
    int runningCount,
    int completedCount,
    int failedCount,
  ) {
    return ResponsiveStatRow(
      cards: [
        _buildKpiCard(
          colors,
          title: 'Tổng số tác vụ',
          value: totalCount.toString(),
          icon: Icons.layers_rounded,
          color: colors.primary,
          filterKey: 'all',
        ),
        _buildKpiCard(
          colors,
          title: 'Chờ xử lý',
          value: pendingCount.toString(),
          icon: Icons.schedule_rounded,
          color: colors.warning,
          filterKey: 'pending',
        ),
        _buildKpiCard(
          colors,
          title: 'Đang chạy',
          value: runningCount.toString(),
          icon: Icons.autorenew_rounded,
          color: colors.info,
          filterKey: 'running',
        ),
        _buildKpiCard(
          colors,
          title: 'Hoàn thành',
          value: completedCount.toString(),
          icon: Icons.check_circle_rounded,
          color: colors.success,
          filterKey: 'completed',
        ),
        _buildKpiCard(
          colors,
          title: 'Có máy lỗi / Thất bại',
          value: failedCount.toString(),
          icon: Icons.error_rounded,
          color: colors.danger,
          filterKey: 'failed',
        ),
      ],
    );
  }

  Widget _buildToolbar(
    AppColorPalette colors,
    int totalCount,
    int pendingCount,
    int runningCount,
    int completedCount,
    int failedCount,
  ) {
    return ResponsiveFilterBar(
      leading: TextField(
        style: TextStyle(color: colors.textPrimary, fontSize: 13),
        decoration: InputDecoration(
          hintText: 'Tìm kiếm theo tên tác vụ, gói cài đặt...',
          hintStyle: TextStyle(color: colors.textMuted, fontSize: 13),
          prefixIcon:
              Icon(Icons.search_rounded, size: 18, color: colors.textSecondary),
          filled: true,
          fillColor: colors.surface,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: colors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: colors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: colors.primary),
          ),
        ),
        onChanged: (val) => _filter(search: val.trim()),
      ),
      children: [
        AppDropdown<AppDropdownItem<String>>(
          key: ValueKey((
            _selectedStatusFilter,
            totalCount,
            pendingCount,
            runningCount,
            completedCount,
            failedCount
          )),
          width: 240,
          initialItem: AppDropdownItem(
              value: _selectedStatusFilter,
              label: {
                'all': 'Tất cả ($totalCount)',
                'pending': 'Chờ xử lý ($pendingCount)',
                'running': 'Đang chạy ($runningCount)',
                'completed': 'Hoàn thành ($completedCount)',
                'failed': 'Lỗi ($failedCount)',
                'cancelled':
                    'Đã hủy (${_jobs.where((j) => j.isCancelled).length})'
              }[_selectedStatusFilter]!),
          items: [
            AppDropdownItem(value: 'all', label: 'Tất cả ($totalCount)'),
            AppDropdownItem(
                value: 'pending', label: 'Chờ xử lý ($pendingCount)'),
            AppDropdownItem(
                value: 'running', label: 'Đang chạy ($runningCount)'),
            AppDropdownItem(
                value: 'completed', label: 'Hoàn thành ($completedCount)'),
            AppDropdownItem(value: 'failed', label: 'Lỗi ($failedCount)'),
            AppDropdownItem(
                value: 'cancelled',
                label: 'Đã hủy (${_jobs.where((j) => j.isCancelled).length})')
          ],
          onChanged: (item) {
            if (item != null) {
              _filter(status: item.value);
            }
          },
        )
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final totalCount = _jobs.length;
    final pendingCount = _jobs.where((j) => j.status == 'pending').length;
    final runningCount = _jobs.where((j) => j.isRunning).length;
    final completedCount = _jobs.where((j) => j.isCompleted).length;
    final failedCount = _jobs.where((j) => j.hasErrors).length;
    final filtered = _filteredJobs;

    if (context.isDesktop) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: Padding(
          padding: context.pagePadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(colors),
              const SizedBox(height: 16),
              _buildKpis(colors, totalCount, pendingCount, runningCount,
                  completedCount, failedCount),
              const SizedBox(height: 16),
              _buildToolbar(colors, totalCount, pendingCount, runningCount,
                  completedCount, failedCount),
              const SizedBox(height: 12),
              Expanded(
                child: _buildJobTableContent(colors, filtered),
              ),
            ],
          ),
        ),
      );
    }

    final toolbarExtent = (context.isCompact ? 132.0 : 64.0) + 24;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SliverAdaptiveBody(
        header: Padding(
          padding: context.pagePadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(colors),
              const SizedBox(height: 16),
              _buildKpis(colors, totalCount, pendingCount, runningCount,
                  completedCount, failedCount),
            ],
          ),
        ),
        toolbarExtent: toolbarExtent,
        toolbarBackground: colors.background,
        toolbar: SizedBox(
          height: toolbarExtent,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              context.pagePadding.left,
              12,
              context.pagePadding.right,
              12,
            ),
            child: _buildToolbar(colors, totalCount, pendingCount, runningCount,
                completedCount, failedCount),
          ),
        ),
        slivers: [
          if (_isLoading)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: CircularProgressIndicator(color: colors.primary),
              ),
            )
          else if (filtered.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _buildJobsEmptyState(colors),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                context.pagePadding.left,
                8,
                context.pagePadding.right,
                24,
              ),
              sliver: SliverList.separated(
                itemCount: filtered.length,
                separatorBuilder: (_, __) => const SizedBox(height: 12),
                itemBuilder: (ctx, index) =>
                    _buildJobCard(ctx, filtered[index], colors),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildJobTableContent(
      AppColorPalette colors, List<JobModel> filtered) {
    if (_isLoading) {
      return Center(child: CircularProgressIndicator(color: colors.primary));
    }
    if (filtered.isEmpty) return _buildJobsEmptyState(colors);
    final model = _tableModel ??= DaviModel<JobModel>(rows: filtered, columns: [
      DaviColumn<JobModel>(
          id: 'name',
          name: 'Tên tác vụ & Gói',
          width: 300,
          grow: 1,
          dataComparator: (_, __, a, b) => a.name.compareTo(b.name),
          cellWidget: (params) {
            final job = params.data;
            final colors = AppColors.of(context);
            return Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.rocket_launch_rounded,
                      size: 18, color: colors.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        job.name.isNotEmpty ? job.name : 'Tác vụ #${job.id}',
                        style: TextStyle(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 13),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        job.packageName.isNotEmpty
                            ? job.packageName
                            : (job.packageId > 0
                                ? 'Gói #${job.packageId}'
                                : '—'),
                        style: TextStyle(
                            color: colors.textSecondary, fontSize: 12),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            );
          }),
      DaviColumn<JobModel>(
          id: 'targets',
          name: 'Mục tiêu',
          width: 150,
          dataComparator: (_, __, a, b) =>
              a.targetCount.compareTo(b.targetCount),
          cellWidget: (params) {
            final job = params.data;
            final colors = AppColors.of(context);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  job.targetType == 'all'
                      ? 'Toàn hệ thống'
                      : (job.targetType == 'group' ? 'Theo nhóm' : 'Chỉ định'),
                  style: TextStyle(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 13),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '${job.targetCount} máy trạm',
                  style: TextStyle(color: colors.textMuted, fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            );
          }),
      DaviColumn<JobModel>(
          id: 'progress',
          name: 'Tiến độ hoàn thành',
          width: 280,
          grow: 1,
          dataComparator: (_, __, a, b) =>
              a.progressFraction.compareTo(b.progressFraction),
          cellWidget: (params) {
            final job = params.data;
            final colors = AppColors.of(context);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        '${job.successCount}/${job.targetCount} máy (${job.successPercent}%)',
                        style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (job.runningCount > 0) ...[
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '${job.runningCount} đang chạy',
                          style: TextStyle(
                              color: colors.info,
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              fontFeatures: AppDesignTokens.tabular),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ] else if (job.failedCount > 0) ...[
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '${job.failedCount} lỗi',
                          style: TextStyle(
                              color: colors.danger,
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              fontFeatures: AppDesignTokens.tabular),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: SizedBox(
                    height: 6,
                    child: job.targetCount == 0
                        ? LinearProgressIndicator(
                            value: 0,
                            backgroundColor: colors.border,
                          )
                        : Row(
                            children: [
                              if (job.successCount > 0)
                                Expanded(
                                  flex: job.successCount,
                                  child: Container(color: colors.success),
                                ),
                              if (job.runningCount > 0)
                                Expanded(
                                  flex: job.runningCount,
                                  child: Container(color: colors.info),
                                ),
                              if (job.failedCount > 0)
                                Expanded(
                                  flex: job.failedCount,
                                  child: Container(color: colors.danger),
                                ),
                              if (job.pendingCount > 0)
                                Expanded(
                                  flex: job.pendingCount,
                                  child: Container(
                                      color: colors.textMuted
                                          .withValues(alpha: 0.25)),
                                ),
                            ],
                          ),
                  ),
                ),
              ],
            );
          }),
      DaviColumn<JobModel>(
          id: 'status',
          name: 'Trạng thái',
          width: 150,
          dataComparator: (_, __, a, b) => a.status.compareTo(b.status),
          cellWidget: (params) {
            final job = params.data;
            final colors = AppColors.of(context);
            return _buildStatusBadge(colors, job);
          }),
      DaviColumn<JobModel>(
          id: 'createdAt',
          name: 'Thời điểm tạo',
          width: 170,
          dataComparator: (_, __, a, b) => a.createdAt.compareTo(b.createdAt),
          cellWidget: (params) {
            final job = params.data;
            final colors = AppColors.of(context);
            return Text(
              job.createdAt,
              style: TextStyle(color: colors.textMuted, fontSize: 12),
              overflow: TextOverflow.ellipsis,
            );
          }),
      DaviColumn<JobModel>(
          id: 'actions',
          name: 'Thao tác',
          width: 180,
          sortable: false,
          cellFocusTraversalEnabled: true,
          cellWidget: (params) {
            final job = params.data;
            final colors = AppColors.of(context);
            return Row(
              children: [
                IconButton(
                  icon: Icon(Icons.visibility_rounded,
                      size: 18, color: colors.primary),
                  tooltip: 'Xem chi tiết & Logs',
                  onPressed: () {
                    JobDetailDialog.show(
                      context,
                      jobId: job.id,
                      jobName: job.name,
                      onJobUpdated: () => _loadJobs(silent: true),
                    );
                  },
                ),
                if (job.isRunning || job.isPending)
                  IconButton(
                    icon: Icon(Icons.cancel_outlined,
                        size: 18, color: colors.danger),
                    tooltip: 'Hủy tác vụ',
                    onPressed: () => _cancelJob(job),
                  )
                else if (job.hasErrors || job.isCancelled)
                  IconButton(
                    icon: Icon(Icons.refresh_rounded,
                        size: 18, color: colors.warning),
                    tooltip: 'Thử lại tác vụ',
                    onPressed: () => _retryJob(job),
                  ),
                IconButton(
                  icon: Icon(Icons.delete_outline_rounded,
                      size: 18, color: colors.textMuted),
                  tooltip: 'Xóa tác vụ',
                  onPressed: () => _deleteJob(job),
                ),
              ],
            );
          }),
    ]);
    return AppTable(
      child: Davi<JobModel>(
        model,
        columnWidthBehavior: ColumnWidthBehavior.scrollable,
        semanticsEnabled: true,
        onRowTap: (job) => JobDetailDialog.show(
          context,
          jobId: job.id,
          jobName: job.name,
          onJobUpdated: () => _loadJobs(silent: true),
        ),
      ),
    );
  }

  Widget _buildJobsEmptyState(AppColorPalette colors) {
    final isFiltered =
        _selectedStatusFilter != 'all' || _searchQuery.isNotEmpty;

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.assignment_outlined, size: 44, color: colors.textMuted),
          const SizedBox(height: 8),
          Text(
            _jobs.isEmpty
                ? 'Chưa có tác vụ cài đặt nào được tạo.'
                : 'Không tìm thấy tác vụ phù hợp bộ lọc.',
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.textSecondary, fontSize: 13),
          ),
          if (isFiltered) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              icon: const Icon(Icons.filter_alt_off_rounded, size: 14),
              label: const Text('Bỏ bộ lọc'),
              onPressed: () {
                _filter(status: 'all', search: '');
              },
            ),
          ],
        ],
      ),
    );
  }

  /// Stacked job layout for phones and tablets.
  Widget _buildJobCard(
    BuildContext context,
    JobModel job,
    AppColorPalette colors,
  ) {
    return InkWell(
      onTap: () => JobDetailDialog.show(
        context,
        jobId: job.id,
        jobName: job.name,
        onJobUpdated: () => _loadJobs(silent: true),
      ),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.rocket_launch_rounded,
                      size: 18, color: colors.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        job.name.isNotEmpty ? job.name : 'Tác vụ #${job.id}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        job.packageName.isNotEmpty
                            ? job.packageName
                            : (job.packageId > 0
                                ? 'Gói #${job.packageId}'
                                : '—'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: colors.textSecondary, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _buildStatusBadge(colors, job),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  job.targetType == 'all'
                      ? 'Toàn hệ thống'
                      : (job.targetType == 'group' ? 'Theo nhóm' : 'Chỉ định'),
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                Text(
                  '${job.successCount}/${job.targetCount} máy · ${job.successPercent}%',
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 6,
                child: job.targetCount == 0
                    ? LinearProgressIndicator(
                        value: 0, backgroundColor: colors.border)
                    : Row(
                        children: [
                          if (job.successCount > 0)
                            Expanded(
                              flex: job.successCount,
                              child: Container(color: colors.success),
                            ),
                          if (job.runningCount > 0)
                            Expanded(
                              flex: job.runningCount,
                              child: Container(color: colors.info),
                            ),
                          if (job.failedCount > 0)
                            Expanded(
                              flex: job.failedCount,
                              child: Container(color: colors.danger),
                            ),
                          if (job.pendingCount > 0)
                            Expanded(
                              flex: job.pendingCount,
                              child: Container(
                                color: colors.textMuted.withValues(alpha: 0.25),
                              ),
                            ),
                        ],
                      ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    job.createdAt,
                    style: TextStyle(color: colors.textMuted, fontSize: 11),
                  ),
                ),
                if (job.isRunning || job.isPending)
                  TextButton.icon(
                    icon: const Icon(Icons.cancel_outlined, size: 14),
                    label: const Text('Hủy'),
                    onPressed: () => _cancelJob(job),
                  )
                else if (job.hasErrors || job.isCancelled)
                  TextButton.icon(
                    icon: const Icon(Icons.refresh_rounded, size: 14),
                    label: const Text('Thử lại'),
                    onPressed: () => _retryJob(job),
                  ),
                IconButton(
                  icon: Icon(Icons.delete_outline_rounded,
                      size: 18, color: colors.textMuted),
                  tooltip: 'Xóa tác vụ',
                  onPressed: () => _deleteJob(job),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildKpiCard(
    AppColorPalette colors, {
    required String title,
    required String value,
    required IconData icon,
    required Color color,
    required String filterKey,
  }) {
    final isSelected = _selectedStatusFilter == filterKey;
    // Plain widget, no Expanded: ResponsiveStatRow does the flexing per
    // breakpoint, so a nested Expanded would collapse the card on phones.
    return Tooltip(
      message: 'Lọc theo: $title',
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          _filter(status: isSelected ? 'all' : filterKey);
        },
        child: AnimatedContainer(
          duration: AppDesignTokens.medium,
          curve: AppDesignTokens.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            color: isSelected ? colors.surfaceContainerHigh : colors.surface,
            borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
            border: Border.all(
              color: isSelected ? color : colors.border,
              width: isSelected ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Icon(icon, size: 16, color: isSelected ? color : colors.textMuted),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: isSelected ? color : colors.textSecondary,
                        fontSize: 12,
                        fontWeight:
                            isSelected ? FontWeight.w500 : FontWeight.w400,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      value,
                      style: AppDesignTokens.mono(
                        colors.textPrimary,
                        size: 18,
                        weight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusBadge(AppColorPalette colors, JobModel job) {
    Color badgeColor;
    String label;
    bool isPulsing = false;

    if (job.isRunning) {
      badgeColor = colors.info;
      label = 'Đang chạy';
      isPulsing = true;
    } else if (job.isCompleted) {
      badgeColor = colors.success;
      label = 'Hoàn thành';
    } else if (job.isCancelled) {
      badgeColor = colors.textMuted;
      label = 'Đã hủy';
    } else if (job.status == 'failed') {
      badgeColor = colors.danger;
      label = 'Thất bại';
    } else {
      badgeColor = colors.warning;
      label = job.isPending ? 'Chờ xử lý' : job.status;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: badgeColor.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isPulsing) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: badgeColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                color: badgeColor,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

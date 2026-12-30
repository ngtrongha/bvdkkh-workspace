import 'package:davi/davi.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/app_table.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/os_icon.dart';
import '../../../../shared/widgets/sliver_adaptive_body.dart';
import '../../data/models/session_model.dart';
import '../../data/repositories/session_repository.dart';

class SessionsPage extends StatefulWidget {
  const SessionsPage({super.key});

  @override
  State<SessionsPage> createState() => _SessionsPageState();
}

class _SessionsPageState extends State<SessionsPage> {
  /// Toolbar extent on compact views.
  static const double _toolbarExtent = 60;

  final TextEditingController _searchController = TextEditingController();
  List<SessionModel> _sessions = [];
  int _total = 0;
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadSessions();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadSessions() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final keyword = _searchController.text.trim();
    try {
      final res = await getIt<SessionRepository>().getSessions(
        deviceCode: keyword.isNotEmpty ? keyword : null,
        username: keyword.isNotEmpty ? keyword : null,
        size: 50,
      );
      if (mounted) {
        setState(() {
          _sessions = res.records;
          _total = res.total;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.toString());
        AppToast.error(
          context,
          title: 'Lỗi tải danh sách phiên',
          description: e.toString(),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _killSession(SessionModel sess) async {
    final colors = AppColors.of(context);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.border),
        ),
        title: Row(
          children: [
            Icon(Icons.warning_amber_rounded,
                color: AppColors.danger, size: 24),
            const SizedBox(width: 10),
            Text(
              'Xác nhận ngắt kết nối',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        content: Text(
          'Bạn có chắc chắn muốn thu hồi token và ngắt kết nối phiên làm việc của máy trạm ${sess.deviceCode}${sess.username.isNotEmpty ? " (Người dùng: ${sess.username})" : ""} không?',
          style: TextStyle(color: colors.textSecondary, fontSize: 13.5),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Hủy'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Ngắt kết nối ngay'),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      try {
        final success =
            await getIt<SessionRepository>().killSessions([sess.id]);
        if (mounted) {
          if (success) {
            AppToast.success(
              context,
              title: 'Ngắt phiên thành công',
              description:
                  'Đã thu hồi token phiên làm việc của máy ${sess.deviceCode}.',
            );
            _loadSessions();
          } else {
            AppToast.error(
              context,
              title: 'Thao tác thất bại',
              description: 'Máy chủ không thể ngắt phiên này.',
            );
          }
        }
      } catch (e) {
        if (mounted) {
          AppToast.error(
            context,
            title: 'Lỗi thực thi',
            description: e.toString(),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isDesktop = context.isDesktop;

    if (isDesktop) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: Padding(
          padding: context.pagePadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(colors, true),
              const SizedBox(height: 12),
              SizedBox(height: _toolbarExtent, child: _buildToolbar(colors, true)),
              const SizedBox(height: 12),
              Expanded(
                child: _isLoading
                    ? Center(
                        child: CircularProgressIndicator(color: colors.primary))
                    : _errorMessage != null
                        ? _buildErrorState(colors)
                        : _sessions.isEmpty
                            ? _buildEmptyState(colors)
                            : _buildTable(colors),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SliverAdaptiveBody(
        header: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
          child: _buildHeader(colors, false),
        ),
        toolbarExtent: _toolbarExtent,
        toolbarBackground: colors.background,
        toolbar: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: SizedBox(height: _toolbarExtent, child: _buildToolbar(colors, false)),
        ),
        slivers: [
          if (_isLoading)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: CircularProgressIndicator(color: colors.primary),
              ),
            )
          else if (_errorMessage != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _buildErrorState(colors),
            )
          else if (_sessions.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _buildEmptyState(colors),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
              sliver: SliverList.separated(
                itemCount: _sessions.length,
                itemBuilder: (ctx, index) =>
                    _buildSessionCard(ctx, _sessions[index], colors),
                separatorBuilder: (_, __) => const SizedBox(height: 8),
              ),
            ),
        ],
      ),
    );
  }

  /// Stacked layout for phones. The desktop table needs ~830px of fixed
  /// columns, which does not fit a 320-430px viewport.
  Widget _buildSessionCard(
    BuildContext context,
    SessionModel sess,
    AppColorPalette colors,
  ) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: colors.surfaceContainerHigh,
                child: Text(
                  sess.username.isNotEmpty
                      ? sess.username[0].toUpperCase()
                      : 'U',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w500,
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  sess.username.isNotEmpty ? sess.username : 'Chưa gán User',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: sess.username.isNotEmpty
                        ? colors.textPrimary
                        : colors.textMuted,
                    fontWeight: FontWeight.w500,
                    fontSize: 13,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHigh,
                  borderRadius:
                      BorderRadius.circular(AppDesignTokens.radiusTag),
                  border: Border.all(color: colors.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: colors.success,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Đang hoạt động',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _kv(colors, 'Mã thiết bị', sess.deviceCode, mono: true),
          _kv(colors, 'Thiết bị',
              sess.deviceName.isEmpty ? sess.displayOs : sess.deviceName),
          _kv(colors, 'Hệ điều hành', sess.displayOs),
          _kv(colors, 'Bắt đầu', sess.createdAt),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.power_settings_new_rounded, size: 14),
              label: const Text('Ngắt phiên'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.danger,
                side: BorderSide(color: AppColors.danger.withValues(alpha: 0.4)),
                padding: const EdgeInsets.symmetric(vertical: 10),
                textStyle: const TextStyle(fontSize: 12),
              ),
              onPressed: () => _killSession(sess),
            ),
          ),
        ],
      ),
    );
  }

  Widget _kv(
    AppColorPalette colors,
    String label,
    String value, {
    bool mono = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: TextStyle(fontSize: 11, color: colors.textMuted),
            ),
          ),
          Expanded(
            child: Text(
              value.isEmpty ? '—' : value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontFamily: mono ? 'monospace' : null,
                color: mono ? colors.primary : colors.textPrimary,
                fontWeight: mono ? FontWeight.bold : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(AppColorPalette colors, bool isDesktop) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: colors.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(Icons.laptop_chromebook_rounded,
              color: colors.primary, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Phiên Kết Nối Đang Hoạt Động (Active Sessions)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: isDesktop ? 19 : 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                'Giám sát các thiết bị đang đăng nhập hệ thống và ngắt kết nối khẩn cấp',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style:
                    TextStyle(color: colors.textSecondary, fontSize: 12),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        IconButton(
          icon: Icon(Icons.refresh_rounded, color: colors.primary, size: 20),
          tooltip: 'Làm mới danh sách',
          style: IconButton.styleFrom(
            backgroundColor: colors.surface,
            side: BorderSide(color: colors.border),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          onPressed: _loadSessions,
        ),
      ],
    );
  }

  Widget _buildToolbar(AppColorPalette colors, bool isDesktop) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          // Stat Pill
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: colors.success.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(AppDesignTokens.radiusTag),
              border: Border.all(color: colors.success.withValues(alpha: 0.25)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: colors.success,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '$_total phiên trực tuyến',
                  style: TextStyle(
                    color: colors.success,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    fontFeatures: AppDesignTokens.tabular,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          const Spacer(),

          // Search Field
          if (isDesktop)
            SizedBox(
              width: 280,
              height: 36,
              child: TextField(
                controller: _searchController,
                onSubmitted: (_) => _loadSessions(),
                style: TextStyle(color: colors.textPrimary, fontSize: 12.5),
                decoration: InputDecoration(
                  hintText: 'Tìm ID máy, người dùng',
                  hintStyle: TextStyle(color: colors.textMuted, fontSize: 12),
                  prefixIcon: Icon(Icons.search_rounded,
                      size: 16, color: colors.textMuted),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 14),
                          padding: EdgeInsets.zero,
                          onPressed: () {
                            _searchController.clear();
                            _loadSessions();
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: colors.surfaceDark,
                  contentPadding: EdgeInsets.zero,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: colors.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: colors.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: colors.primary, width: 1.5),
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: SizedBox(
                height: 36,
                child: TextField(
                  controller: _searchController,
                  onSubmitted: (_) => _loadSessions(),
                  style: TextStyle(color: colors.textPrimary, fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: 'Tìm',
                    hintStyle: TextStyle(color: colors.textMuted, fontSize: 12),
                    prefixIcon: Icon(Icons.search_rounded,
                        size: 16, color: colors.textMuted),
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear_rounded, size: 14),
                            padding: EdgeInsets.zero,
                            onPressed: () {
                              _searchController.clear();
                              _loadSessions();
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: colors.surfaceDark,
                    contentPadding: EdgeInsets.zero,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: colors.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: colors.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: colors.primary, width: 1.5),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTable(AppColorPalette colors) {
    final model = DaviModel<SessionModel>(
      rows: _sessions,
      columns: [
        DaviColumn<SessionModel>(
          id: 'user',
          name: 'Người dùng',
          grow: 1,
          width: 160,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.username.compareTo(b.username),
          cellWidget: (params) {
            final sess = params.data;
            return Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: colors.primary.withValues(alpha: 0.12),
                  child: Text(
                    sess.username.isNotEmpty
                        ? sess.username[0].toUpperCase()
                        : 'U',
                    style: TextStyle(
                      color: colors.primary,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    sess.username.isNotEmpty
                        ? sess.username
                        : 'Chưa gán User',
                    style: TextStyle(
                      color: sess.username.isNotEmpty
                          ? colors.textPrimary
                          : colors.textMuted,
                      fontWeight: FontWeight.w600,
                      fontSize: 12.5,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            );
          },
        ),
        DaviColumn<SessionModel>(
          id: 'device',
          name: 'Thiết bị (Mã thiết bị)',
          grow: 2,
          width: 220,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              a.deviceCode.compareTo(b.deviceCode),
          cellWidget: (params) {
            final sess = params.data;
            return Row(
              children: [
                Text(
                  sess.deviceCode,
                  style: TextStyle(
                    color: colors.primary,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: Icon(Icons.copy_rounded,
                      size: 13, color: colors.textSecondary),
                  tooltip: 'Sao chép ID',
                  onPressed: () {
                    Clipboard.setData(
                        ClipboardData(text: sess.deviceCode));
                    AppToast.info(
                      context,
                      title: 'Đã sao chép',
                      description: 'Đã sao chép ID ${sess.deviceCode}',
                    );
                  },
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
                if (sess.deviceName.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '(${sess.deviceName})',
                      style: TextStyle(
                        color: colors.textMuted,
                        fontSize: 11.5,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
        DaviColumn<SessionModel>(
          id: 'os',
          name: 'Hệ điều hành',
          width: 140,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.deviceOs.compareTo(b.deviceOs),
          cellWidget: (params) {
            final sess = params.data;
            return Row(
              children: [
                OsIcon(os: sess.deviceOs, size: 14),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    sess.displayOs,
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 12,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            );
          },
        ),
        DaviColumn<SessionModel>(
          id: 'createdAt',
          name: 'Thời điểm tạo / Hết hạn',
          grow: 1,
          width: 180,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              a.createdAt.compareTo(b.createdAt),
          cellWidget: (params) {
            final sess = params.data;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  sess.createdAt,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                if (sess.expired.isNotEmpty)
                  Text(
                    'Hết hạn: ${sess.expired}',
                    style: TextStyle(
                      color: colors.textMuted,
                      fontSize: 10.5,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            );
          },
        ),
        DaviColumn<SessionModel>(
          id: 'actions',
          name: 'Thao tác',
          width: 200,
          sortable: false,
          cellWidget: (params) {
            final sess = params.data;
            return Align(
              alignment: Alignment.centerLeft,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: colors.danger.withValues(alpha: 0.12),
                  foregroundColor: colors.danger,
                  elevation: 0,
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 6),
                  shape: RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.circular(AppDesignTokens.radiusControl),
                    side: BorderSide(
                        color: colors.danger.withValues(alpha: 0.3)),
                  ),
                ),
                onPressed: () => _killSession(sess),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.power_settings_new_rounded, size: 13),
                    SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        'Ngắt phiên',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );

    return AppTable(
      child: Davi<SessionModel>(
        model,
        columnWidthBehavior: ColumnWidthBehavior.scrollable,
      ),
    );
  }

  Widget _buildEmptyState(AppColorPalette colors) {
    return Center(
      child: Container(
        padding: const EdgeInsets.all(32),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.devices_other_rounded,
                  size: 40, color: colors.primary),
            ),
            const SizedBox(height: 16),
            Text(
              'Không có phiên đăng nhập nào đang hoạt động',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Khi các máy trạm BVĐKKH - Remote đăng nhập vào Server, danh sách phiên làm việc sẽ hiển thị tại đây.',
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
            ),
            const SizedBox(height: 18),
            OutlinedButton.icon(
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Làm mới'),
              onPressed: _loadSessions,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState(AppColorPalette colors) {
    return Center(
      child: Container(
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded,
                size: 44, color: AppColors.danger),
            const SizedBox(height: 14),
            Text(
              'Lỗi tải danh sách phiên làm việc',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _errorMessage ?? 'Đã xảy ra lỗi không xác định',
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.textSecondary, fontSize: 12),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Thử lại'),
              onPressed: _loadSessions,
            ),
          ],
        ),
      ),
    );
  }
}

import 'dart:math';
import 'package:davi/davi.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/app_table.dart';
import '../../../../shared/widgets/app_dropdown.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/os_icon.dart';
import '../../../../shared/widgets/responsive_layouts.dart';
import '../../../../shared/widgets/responsive_page_header.dart';
import '../../../../shared/widgets/sliver_adaptive_body.dart';
import '../../data/models/package_model.dart';
import '../../data/repositories/deployment_repository.dart';
import '../widgets/create_job_dialog.dart';
import '../widgets/edit_package_dialog.dart';
import '../widgets/package_detail_dialog.dart';
import '../widgets/upload_package_dialog.dart';

class PackagesPage extends StatefulWidget {
  const PackagesPage({super.key});

  @override
  State<PackagesPage> createState() => _PackagesPageState();
}

class _PackagesPageState extends State<PackagesPage> {
  List<PackageModel> _packages = [];
  bool _isLoading = true;
  final TextEditingController _searchController = TextEditingController();
  String _selectedFilter = 'all';

  @override
  void initState() {
    super.initState();
    _loadPackages();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _loadPackages() async {
    setState(() => _isLoading = true);
    try {
      final res = await getIt<DeploymentRepository>().getPackages(size: 100);
      if (mounted) {
        setState(() => _packages = res.records);
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(
          context,
          title: 'Lỗi tải danh sách gói',
          description: e.toString(),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
    final i = (log(bytes) / log(1024)).floor();
    return '${(bytes / pow(1024, i)).toStringAsFixed(1)} ${suffixes[i]}';
  }

  List<PackageModel> get _filteredPackages {
    final query = _searchController.text.trim().toLowerCase();
    return _packages.where((pkg) {
      // Category filter
      if (_selectedFilter == 'windows' &&
          !pkg.os.toLowerCase().contains('win')) {
        return false;
      }
      if (_selectedFilter == 'linux' &&
          !pkg.os.toLowerCase().contains('linux')) {
        return false;
      }
      if (_selectedFilter == 'macos' && !pkg.os.toLowerCase().contains('mac')) {
        return false;
      }
      if (_selectedFilter == 'scripts' && !pkg.isScript) {
        return false;
      }
      if (_selectedFilter == 'patches' && !pkg.isZip) {
        return false;
      }

      // Keyword query
      if (query.isNotEmpty) {
        final matchesName = pkg.name.toLowerCase().contains(query);
        final matchesDesc = pkg.description.toLowerCase().contains(query);
        final matchesFile = pkg.fileName.toLowerCase().contains(query);
        final matchesVer = pkg.version.toLowerCase().contains(query);
        return matchesName || matchesDesc || matchesFile || matchesVer;
      }
      return true;
    }).toList();
  }

  void _openUploadDialog() {
    UploadPackageDialog.show(
      context,
      onSuccess: _loadPackages,
    );
  }

  void _downloadPackage(PackageModel pkg) async {
    final url = Uri.parse('/api/admin/deployment/packages/${pkg.id}/download');
    try {
      if (await canLaunchUrl(url)) {
        await launchUrl(url, mode: LaunchMode.externalApplication);
      } else {
        if (mounted) {
          AppToast.error(context, title: 'Không thể mở liên kết tải xuống');
        }
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context,
            title: 'Lỗi tải xuống', description: e.toString());
      }
    }
  }

  void _deletePackage(PackageModel pkg) async {
    final colors = AppColors.of(context);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xác nhận Xóa Gói Phần Mềm'),
        content: Text(
          'Bạn có chắc chắn muốn xóa gói "${pkg.name} (${pkg.version})"?\n'
          'Tất cả dữ liệu cài đặt và file lưu trữ trên máy chủ sẽ bị xóa vĩnh viễn.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Hủy'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Xóa vĩnh viễn'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    try {
      final ok = await getIt<DeploymentRepository>().deletePackage(pkg.id);
      if (!mounted) return;
      if (ok) {
        AppToast.success(
          context,
          title: 'Đã xóa gói',
          description: 'Gói "${pkg.name}" đã được xóa thành công.',
        );
        _loadPackages();
      } else {
        AppToast.error(context, title: 'Không thể xóa gói');
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context,
            title: 'Lỗi xóa gói', description: e.toString());
      }
    }
  }

  DaviModel<PackageModel> _buildDaviModel(
      AppColorPalette colors, List<PackageModel> filtered) {
    return DaviModel<PackageModel>(
      rows: filtered,
      columns: [
        DaviColumn<PackageModel>(
          id: 'name',
          name: 'Tên gói phần mềm',
          grow: 2,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.name.compareTo(b.name),
          cellWidget: (params) {
            final pkg = params.data;
            return Row(
              children: [
                _buildTypeIcon(pkg, colors),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              pkg.name,
                              style: TextStyle(
                                color: colors.textPrimary,
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          _buildTypeBadge(pkg, colors),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        pkg.fileName.isNotEmpty
                            ? pkg.fileName
                            : (pkg.description.isNotEmpty
                                ? pkg.description
                                : 'Không có ghi chú'),
                        style: TextStyle(
                          color: colors.textSecondary,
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
        DaviColumn<PackageModel>(
          id: 'version',
          name: 'Phiên bản',
          width: 110,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.version.compareTo(b.version),
          cellWidget: (params) {
            final pkg = params.data;
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: colors.surfaceDark,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: colors.border),
              ),
              child: Text(
                pkg.version,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            );
          },
        ),
        DaviColumn<PackageModel>(
          id: 'platform',
          name: 'Nền tảng & Arch',
          width: 160,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.os.compareTo(b.os),
          cellWidget: (params) {
            final pkg = params.data;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OsIcon(os: pkg.os, size: 16),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        pkg.os,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w500,
                          fontSize: 12,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        pkg.architecture,
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 10,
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
        DaviColumn<PackageModel>(
          id: 'size',
          name: 'Dung lượng',
          width: 110,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.fileSize.compareTo(b.fileSize),
          cellWidget: (params) {
            final pkg = params.data;
            return Text(
              pkg.formattedSize,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            );
          },
        ),
        DaviColumn<PackageModel>(
          id: 'status',
          name: 'Trạng thái',
          // 140, not 120: the badge (dot + label + padding) measured 138px, so
          // 120 clipped it by 18px.
          width: 140,
          sortable: true,
          dataComparator: (va, vb, a, b) {
            if (a.isActive == b.isActive) return 0;
            return a.isActive ? 1 : -1;
          },
          cellWidget: (params) {
            final pkg = params.data;
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: (pkg.isActive ? colors.success : colors.textMuted)
                    .withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: pkg.isActive ? colors.success : colors.textMuted,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    pkg.isActive ? 'Khả dụng' : 'Vô hiệu',
                    style: TextStyle(
                      color: pkg.isActive ? colors.success : colors.textMuted,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        DaviColumn<PackageModel>(
          id: 'actions',
          name: 'Thao tác',
          // 240, not 190: five compact icon buttons plus their gaps measure
          // ~236px, so 190 clipped the last one by 46px.
          width: 240,
          sortable: false,
          cellWidget: (params) {
            final pkg = params.data;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: Icon(Icons.info_outline_rounded,
                      size: 18, color: colors.textSecondary),
                  tooltip: 'Xem chi tiết & Thông số',
                  onPressed: () => PackageDetailDialog.show(
                    context,
                    package: pkg,
                    onUpdated: _loadPackages,
                  ),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(3),
                  constraints: const BoxConstraints(),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: Icon(Icons.rocket_launch_rounded,
                      size: 18, color: colors.primary),
                  tooltip: 'Tạo tác vụ triển khai gói này',
                  onPressed: () async {
                    await showDialog<bool>(
                      context: context,
                      builder: (_) => CreateJobDialog(
                        initialPackage: pkg,
                      ),
                    );
                  },
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(3),
                  constraints: const BoxConstraints(),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: Icon(Icons.edit_outlined,
                      size: 18, color: colors.textSecondary),
                  tooltip: 'Chỉnh sửa thông số gói',
                  onPressed: () => EditPackageDialog.show(
                    context,
                    package: pkg,
                    onUpdated: _loadPackages,
                  ),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(3),
                  constraints: const BoxConstraints(),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: Icon(Icons.download_rounded,
                      size: 18, color: colors.textSecondary),
                  tooltip: 'Tải file về máy',
                  onPressed: () => _downloadPackage(pkg),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(3),
                  constraints: const BoxConstraints(),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(Icons.delete_outline_rounded,
                      size: 18, color: AppColors.danger),
                  tooltip: 'Xóa gói phần mềm',
                  onPressed: () => _deletePackage(pkg),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(3),
                  constraints: const BoxConstraints(),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildHeader(AppColorPalette colors) {
    return ResponsivePageHeader(
      title: 'Kho Gói Phần Mềm & Kịch Bản',
      subtitle:
          'Quản lý bộ cài đặt phần mềm y tế, bản vá Medibox và script tự động hóa',
      actions: [
        IconButton(
          icon: Icon(Icons.refresh_rounded, color: colors.textSecondary),
          tooltip: 'Làm mới danh sách',
          onPressed: _loadPackages,
        ),
        ElevatedButton.icon(
          icon: const Icon(Icons.add_rounded, size: 20),
          label: const Text('Thêm Gói / Kịch bản'),
          style: ElevatedButton.styleFrom(
            backgroundColor: colors.primary,
            foregroundColor: colors.primaryButtonText,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          ),
          onPressed: _openUploadDialog,
        ),
      ],
    );
  }

  Widget _buildKpis(
    AppColorPalette colors,
    int totalPackages,
    int totalStorageBytes,
    int windowsPackages,
    int scriptPackages,
  ) {
    return ResponsiveStatRow(
      cards: [
        _buildKpiCard(
          title: 'Tổng số gói lưu trữ',
          value: '$totalPackages',
          subtitle: 'Đang khả dụng trong kho',
          icon: Icons.inventory_2_rounded,
          color: colors.primary,
          colors: colors,
        ),
        _buildKpiCard(
          title: 'Dung lượng MinIO / Disk',
          value: _formatBytes(totalStorageBytes),
          subtitle: 'Tài nguyên lưu trữ sử dụng',
          icon: Icons.storage_rounded,
          color: colors.primary,
          colors: colors,
        ),
        _buildKpiCard(
          title: 'Phần mềm Windows',
          value: '$windowsPackages',
          subtitle: 'Bộ cài EXE & MSI',
          icon: Icons.window_rounded,
          color: colors.info,
          colors: colors,
        ),
        _buildKpiCard(
          title: 'Script & Bản vá',
          value: '$scriptPackages',
          subtitle: 'PowerShell, Batch & ZIP',
          icon: Icons.terminal_rounded,
          color: colors.textSecondary,
          colors: colors,
        ),
      ],
    );
  }

  Widget _buildToolbar(
    AppColorPalette colors,
    int totalPackages,
    int windowsPackages,
  ) {
    return ResponsiveFilterBar(
      spacing: 16,
      leading: SizedBox(
        height: 40,
        child: TextField(
          controller: _searchController,
          onChanged: (_) => setState(() {}),
          style: TextStyle(color: colors.textPrimary, fontSize: 13),
          decoration: InputDecoration(
            hintText: 'Tìm theo tên gói, mô tả, tên file',
            hintStyle: TextStyle(
              color: colors.textSecondary.withValues(alpha: 0.6),
              fontSize: 13,
            ),
            prefixIcon: Icon(Icons.search_rounded,
                size: 18, color: colors.textSecondary),
            suffixIcon: _searchController.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear_rounded, size: 16),
                    onPressed: () {
                      _searchController.clear();
                      setState(() {});
                    },
                  )
                : null,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 8),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: colors.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: colors.border),
            ),
          ),
        ),
      ),
      children: _filterChips(colors, totalPackages, windowsPackages),
    );
  }

  Widget _buildDesktopContent(
      AppColorPalette colors, List<PackageModel> filtered) {
    if (_isLoading) {
      return Center(child: CircularProgressIndicator(color: colors.primary));
    }
    if (filtered.isEmpty) {
      return _buildEmptyState(colors);
    }
    return AppTable(
        child: Davi<PackageModel>(
      _buildDaviModel(colors, filtered),
      onRowTap: (pkg) => PackageDetailDialog.show(
        context,
        package: pkg,
        onUpdated: _loadPackages,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final totalPackages = _packages.length;
    final totalStorageBytes =
        _packages.fold<int>(0, (sum, p) => sum + p.fileSize);
    final windowsPackages =
        _packages.where((p) => p.os.toLowerCase().contains('win')).length;
    final scriptPackages = _packages.where((p) => p.isScript || p.isZip).length;
    final filtered = _filteredPackages;

    if (context.isDesktop) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: Padding(
          padding: context.pagePadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(colors),
              const SizedBox(height: 4),
              _buildKpis(colors, totalPackages, totalStorageBytes,
                  windowsPackages, scriptPackages),
              const SizedBox(height: 12),
              _buildToolbar(colors, totalPackages, windowsPackages),
              const SizedBox(height: 12),
              Expanded(
                child: _buildDesktopContent(colors, filtered),
              ),
            ],
          ),
        ),
      );
    }

    final toolbarExtent =
        (context.isCompact ? 124.0 : 64.0) + context.pagePadding.vertical;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SliverAdaptiveBody(
        header: Padding(
          padding: context.pagePadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(colors),
              const SizedBox(height: 4),
              _buildKpis(colors, totalPackages, totalStorageBytes,
                  windowsPackages, scriptPackages),
            ],
          ),
        ),
        toolbarExtent: toolbarExtent,
        toolbarBackground: colors.background,
        toolbar: SizedBox(
          height: toolbarExtent,
          child: Padding(
            padding: context.pagePadding,
            child: _buildToolbar(colors, totalPackages, windowsPackages),
          ),
        ),
        slivers: [
          if (_isLoading)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                  child: CircularProgressIndicator(color: colors.primary)),
            )
          else if (filtered.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _buildEmptyState(colors),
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
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (ctx, i) =>
                    _buildPackageCard(ctx, filtered[i], colors),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildKpiCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color color,
    required AppColorPalette colors,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: colors.textMuted,
                    fontSize: 11,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _filterChips(
          AppColorPalette colors, int totalPackages, int windowsPackages) =>
      [
        AppDropdown<AppDropdownItem<String>>(
          key: ValueKey((_selectedFilter, totalPackages, windowsPackages)),
          width: 240,
          initialItem: AppDropdownItem(
              value: _selectedFilter,
              label: {
                'all': 'Tất cả ($totalPackages)',
                'windows': 'Windows ($windowsPackages)',
                'linux': 'Linux',
                'macos': 'macOS',
                'scripts': 'Scripts (.ps1/.bat)',
                'patches': 'Bản vá (.zip)'
              }[_selectedFilter]!),
          items: [
            AppDropdownItem(value: 'all', label: 'Tất cả ($totalPackages)'),
            AppDropdownItem(
                value: 'windows', label: 'Windows ($windowsPackages)'),
            AppDropdownItem(value: 'linux', label: 'Linux'),
            AppDropdownItem(value: 'macos', label: 'macOS'),
            AppDropdownItem(value: 'scripts', label: 'Scripts (.ps1/.bat)'),
            AppDropdownItem(value: 'patches', label: 'Bản vá (.zip)')
          ],
          onChanged: (item) {
            if (item != null) {
              setState(() => _selectedFilter = item.value);
            }
          },
        )
      ];

  /// Stacked package layout for phones and tablets.
  Widget _buildPackageCard(
    BuildContext context,
    PackageModel pkg,
    AppColorPalette colors,
  ) {
    return InkWell(
      onTap: () => PackageDetailDialog.show(
        context,
        package: pkg,
        onUpdated: _loadPackages,
      ),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: colors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(
                    pkg.isScript || pkg.isZip
                        ? Icons.terminal_rounded
                        : Icons.inventory_2_rounded,
                    color: colors.primary,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pkg.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        pkg.os.isEmpty ? '—' : pkg.os.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11, color: colors.textSecondary),
                      ),
                    ],
                  ),
                ),
                if (pkg.isActive)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: colors.success.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text(
                      'Đang dùng',
                      style: TextStyle(
                        color: AppColors.success,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    pkg.formattedSize,
                    style: TextStyle(
                      color: colors.primary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  pkg.typeLabel,
                  style: TextStyle(fontSize: 11, color: colors.textMuted),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTypeIcon(PackageModel pkg, AppColorPalette colors) {
    IconData icon;
    Color color;

    if (pkg.isZip) {
      icon = Icons.folder_zip_rounded;
      color = colors.warning;
    } else if (pkg.isScript) {
      icon = Icons.terminal_rounded;
      color = colors.primary;
    } else if (pkg.isMsi) {
      icon = Icons.layers_rounded;
      color = colors.info;
    } else {
      icon = Icons.inventory_2_rounded;
      color = colors.primary;
    }

    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
        border: Border.all(color: colors.border),
      ),
      child: Icon(icon, color: color, size: 18),
    );
  }

  Widget _buildTypeBadge(PackageModel pkg, AppColorPalette colors) {
    Color color;
    if (pkg.isZip) {
      color = colors.warning;
    } else if (pkg.isScript) {
      color = colors.primary;
    } else if (pkg.isMsi) {
      color = colors.info;
    } else {
      color = colors.primary;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        pkg.typeLabel,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w500,
        ),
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
            Icon(Icons.inventory_2_outlined, size: 48, color: colors.textMuted),
            const SizedBox(height: 16),
            Text(
              'Không tìm thấy gói phần mềm nào',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Hãy thử thay đổi từ khóa tìm kiếm hoặc bộ lọc nền tảng',
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Thêm gói phần mềm mới'),
              style: ElevatedButton.styleFrom(
                backgroundColor: colors.primary,
                foregroundColor: colors.primaryButtonText,
              ),
              onPressed: _openUploadDialog,
            ),
          ],
        ),
      ),
    );
  }
}

import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/security/app_permissions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/adaptive_data_view.dart';
import '../../../../shared/widgets/sliver_adaptive_body.dart';
import '../../../../shared/widgets/app_dropdown.dart';
import '../../../../shared/widgets/responsive_page_header.dart';
import '../../../device_groups/data/models/device_group_model.dart';
import '../../../device_groups/data/repositories/device_group_repository.dart';
import '../../data/models/device_model.dart';
import '../../data/repositories/device_repository.dart';
import '../bloc/device_bloc.dart';
import '../widgets/assign_group_dialog.dart';
import '../widgets/connect_option_dialog.dart';
import '../widgets/device_desktop_table.dart';
import '../widgets/device_detail_dialog.dart';
import '../widgets/device_mobile_card.dart';
import '../widgets/edit_device_note_dialog.dart';
import '../widgets/user_device_binding_card.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';

class DevicesPage extends StatefulWidget {
  const DevicesPage({super.key});

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _selectedDeviceIds = {};

  String _selectedGroupGuid = '';
  String _selectedStatus = '';
  String _selectedVip = 'all';
  String _selectedVersion = '';
  String _selectedSort = 'default';
  int _pageSize = 10;

  List<DeviceGroupModel> _groups = [];
  List<String> _versions = [];

  @override
  void initState() {
    super.initState();
    _loadGroups();
    _loadVersions();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadGroups() async {
    try {
      final repo = getIt<DeviceGroupRepository>();
      final list = await repo.getGroups();
      if (mounted) {
        setState(() => _groups = list);
      }
    } catch (_) {}
  }

  Future<void> _loadVersions() async {
    try {
      final repo = getIt<DeviceRepository>();
      final list = await repo.getVersions();
      if (mounted) {
        setState(() => _versions = list);
      }
    } catch (_) {}
  }

  void _triggerSearch(BuildContext context, {int page = 1}) {
    String? sortBy;
    String? order;
    switch (_selectedSort) {
      case 'name_asc':
        sortBy = 'hostname';
        order = 'asc';
        break;
      case 'name_desc':
        sortBy = 'hostname';
        order = 'desc';
        break;
      case 'id_asc':
        sortBy = 'device_code';
        order = 'asc';
        break;
      case 'id_desc':
        sortBy = 'device_code';
        order = 'desc';
        break;
      case 'recent':
        sortBy = 'updated_at';
        order = 'desc';
        break;
      case 'oldest':
        sortBy = 'updated_at';
        order = 'asc';
        break;
      case 'status':
        sortBy = 'status';
        order = 'desc';
        break;
      default:
        sortBy = null;
        order = null;
    }
    context.read<DeviceBloc>().add(DeviceFetchRequested(
          page: page,
          pageSize: _pageSize,
          keyword: _searchController.text.trim(),
          groupGuid: _selectedGroupGuid,
          status: _selectedStatus,
          vip: _selectedVip,
          version: _selectedVersion,
          sortBy: sortBy ?? '',
          sortOrder: order ?? '',
        ));
  }

  void _resetFilters(BuildContext context) {
    setState(() {
      _searchController.clear();
      _selectedGroupGuid = '';
      _selectedStatus = '';
      _selectedVip = 'all';
      _selectedVersion = '';
      _selectedSort = 'default';
      _selectedDeviceIds.clear();
    });
    context.read<DeviceBloc>().add(DeviceFetchRequested(
          page: 1,
          pageSize: _pageSize,
          keyword: '',
          groupGuid: '',
          status: '',
          vip: 'all',
          version: '',
          sortBy: '',
          sortOrder: '',
        ));
  }

  void _connectDevice(DeviceModel device) {
    ConnectOptionDialog.show(context, device);
  }

  void _showDetail(DeviceModel device) {
    showDialog(
      context: context,
      builder: (ctx) => DeviceDetailDialog(
        device: device,
        onConnect: () => _connectDevice(device),
      ),
    );
  }

  Future<void> _executeWol(DeviceModel device, String? customMac) async {
    AppToast.info(
      context,
      title: 'Đang gửi tín hiệu WOL',
      description: 'Đang phát Magic Packet tới ${device.displayName}...',
      autoCloseDuration: const Duration(seconds: 2),
    );
    final res = await getIt<DeviceRepository>().wakeOnLan(device.deviceCode,
        customMac:
            (customMac != null && customMac.isNotEmpty) ? customMac : null);
    if (!mounted) return;
    if (res['success'] == true) {
      final sentCount = (res['macs'] as List?)?.length ?? 1;
      AppToast.success(
        context,
        title: 'Đã phát tín hiệu WOL',
        description:
            'Đã phát Magic Packet tới $sentCount địa chỉ MAC',
      );
    } else {
      AppToast.error(
        context,
        title: 'Lỗi gửi WOL',
        description: res['message']?.toString() ?? 'Không thể gửi gói tin WOL',
      );
    }
  }

  Future<void> _executeBulkWol(List<String> deviceIds) async {
    AppToast.info(
      context,
      title: 'Đang gửi tín hiệu WOL hàng loạt',
      description: 'Đang phát Magic Packet tới ${deviceIds.length} thiết bị...',
      autoCloseDuration: const Duration(seconds: 2),
    );
    final res = await getIt<DeviceRepository>().bulkWakeOnLan(deviceIds);
    if (!mounted) return;
    if (res['success'] == true) {
      final sentCount = res['sentCount'] ?? deviceIds.length;
      AppToast.success(
        context,
        title: 'Đã phát WOL hàng loạt',
        description:
            'Đã phát gói tin Magic Packet cho $sentCount card mạng',
      );
      setState(() => _selectedDeviceIds.clear());
    } else {
      AppToast.error(
        context,
        title: 'Lỗi gửi WOL',
        description:
            res['message']?.toString() ?? 'Không thể gửi gói tin WOL hàng loạt',
      );
    }
  }

  void _wakeOnLan(BuildContext context, DeviceModel device) {
    final colors = AppColors.of(context);
    final macs = device.macAddresses;
    final customMacController =
        TextEditingController(text: macs.isNotEmpty ? macs.first : '');

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.border),
        ),
        title: Row(
          children: [
            Icon(Icons.power_settings_new_rounded,
                color: colors.warning, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Bật nguồn từ xa (Wake-on-LAN)',
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: context.isCompact ? double.infinity : 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Hệ thống sẽ phát gói tin Magic Packet UDP Broadcast tới thiết bị:',
                style: TextStyle(color: colors.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.surfaceDark,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text('Tên máy: ',
                            style: TextStyle(
                                color: colors.textMuted, fontSize: 12)),
                        Expanded(
                          child: Text(
                            device.hostname.isNotEmpty
                                ? device.hostname
                                : 'Chưa đặt tên',
                            style: TextStyle(
                                color: colors.textPrimary,
                                fontWeight: FontWeight.bold,
                                fontSize: 13),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text('Mã thiết bị: ',
                            style: TextStyle(
                                color: colors.textMuted, fontSize: 12)),
                        Text(
                          device.deviceCode,
                          style: TextStyle(
                              color: colors.primary,
                              fontFamily: 'monospace',
                              fontSize: 12),
                        ),
                      ],
                    ),
                    if (macs.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text('Địa chỉ MAC đã nhận diện:',
                          style:
                              TextStyle(color: colors.textMuted, fontSize: 11)),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: macs
                            .map((m) => Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: colors.surface,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: colors.border),
                                  ),
                                  child: Text(m,
                                      style: const TextStyle(
                                          fontSize: 11,
                                          fontFamily: 'monospace')),
                                ))
                            .toList(),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text('Địa chỉ MAC gửi lệnh (tùy chỉnh nếu cần):',
                  style: TextStyle(color: colors.textSecondary, fontSize: 12)),
              const SizedBox(height: 6),
              TextField(
                controller: customMacController,
                style: TextStyle(
                    color: colors.textPrimary,
                    fontFamily: 'monospace',
                    fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'Ví dụ: 00:11:22:33:44:55',
                  isDense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  prefixIcon: Icon(Icons.settings_ethernet_rounded,
                      size: 18, color: colors.textMuted),
                ),
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Hủy'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.warning,
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.bolt_rounded, size: 16),
            label: const Text('Phát lệnh WOL'),
            onPressed: () {
              final customMac = customMacController.text.trim();
              Navigator.of(ctx).pop();
              _executeWol(device, customMac);
            },
          ),
        ],
      ),
    );
  }

  void _handlePowerAction(BuildContext context, DeviceModel device) {
    final colors = AppColors.of(context);
    final hostname = device.displayName;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.border),
        ),
        title: Row(
          children: [
            Icon(Icons.restart_alt_rounded,
                color: colors.warning, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Khởi động lại: $hostname',
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.success.withValues(alpha: 0.1),
                  borderRadius:
                      BorderRadius.circular(AppDesignTokens.radiusControl),
                  border:
                      Border.all(color: colors.success.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.check_circle_rounded,
                        color: colors.success, size: 18),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Máy trạm đang trực tuyến (Online). Bạn có thể gửi lệnh khởi động lại từ xa hoặc mở phiên điều khiển trực tiếp.',
                        style:
                            TextStyle(color: colors.textPrimary, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Chọn thao tác muốn thực hiện:',
                style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                shape: RoundedRectangleBorder(
                  borderRadius:
                      BorderRadius.circular(AppDesignTokens.radiusControl),
                  side: BorderSide(color: colors.warning.withValues(alpha: 0.4)),
                ),
                tileColor: colors.warning.withValues(alpha: 0.08),
                leading: Icon(Icons.restart_alt_rounded, color: colors.warning),
                title: Text('Khởi động lại từ xa (Restart)',
                    style: TextStyle(
                        fontWeight: FontWeight.w500,
                        fontSize: 13,
                        color: colors.warning)),
                subtitle: const Text('Gửi lệnh khởi động lại hệ thống máy trạm',
                    style: TextStyle(fontSize: 12)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _executePowerAction(device, 'restart');
                },
              ),
              const SizedBox(height: 8),
              ListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                shape: RoundedRectangleBorder(
                  borderRadius:
                      BorderRadius.circular(AppDesignTokens.radiusControl),
                  side: BorderSide(color: colors.border),
                ),
                tileColor: colors.surfaceDark,
                leading:
                    Icon(Icons.cast_connected_rounded, color: colors.primary),
                title: Text('Mở Web Client điều khiển',
                    style: TextStyle(
                        fontWeight: FontWeight.w500,
                        fontSize: 13,
                        color: colors.primary)),
                subtitle: const Text(
                    'Kết nối màn hình từ xa để thao tác trực tiếp',
                    style: TextStyle(fontSize: 11)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _connectDevice(device);
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Đóng', style: TextStyle(color: colors.textSecondary)),
          ),
        ],
      ),
    );
  }

  Future<void> _executePowerAction(DeviceModel device, String action) async {
    final isShutdown = action == 'shutdown';
    final actionLabel =
        isShutdown ? 'Tắt máy (Shutdown)' : 'Khởi động lại (Restart)';
    AppToast.info(
      context,
      title: 'Đang gửi lệnh $actionLabel',
      description: 'Đang gửi lệnh tới ${device.displayName}...',
      autoCloseDuration: const Duration(seconds: 2),
    );
    final res = await getIt<DeviceRepository>()
        .sendPowerAction(device.deviceCode, action);
    if (!mounted) return;
    if (res['success'] == true) {
      AppToast.success(
        context,
        title: 'Đã gửi lệnh $actionLabel',
        description: res['message']?.toString() ??
            'Đã gửi lệnh $actionLabel',
      );
    } else {
      AppToast.error(
        context,
        title: 'Lỗi gửi lệnh',
        description: res['message']?.toString() ?? 'Không thể gửi lệnh nguồn',
      );
    }
  }

  void _confirmBulkWakeOnLan(BuildContext context, List<String> deviceIds) {
    if (deviceIds.isEmpty) return;
    final colors = AppColors.of(context);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.border),
        ),
        title: Row(
          children: [
            Icon(Icons.power_settings_new_rounded,
                color: colors.warning, size: 20),
            const SizedBox(width: 8),
            Text(
              'Bật nguồn hàng loạt (${deviceIds.length} thiết bị)',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
        content: Text(
          'Hệ thống sẽ phát gói tin Wake-on-LAN Magic Packet tới toàn bộ địa chỉ MAC của ${deviceIds.length} thiết bị đã chọn trong mạng broadcast.',
          style: TextStyle(color: colors.textSecondary, fontSize: 13),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Hủy'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.warning,
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.bolt_rounded, size: 16),
            label: const Text('Xác nhận bật nguồn'),
            onPressed: () {
              Navigator.of(ctx).pop();
              _executeBulkWol(deviceIds);
            },
          ),
        ],
      ),
    );
  }

  void _editNote(DeviceModel device) {
    EditDeviceNoteDialog.show(context, device);
  }

  void _openAssignGroupDialog(BuildContext context, List<String> deviceIds) {
    if (deviceIds.isEmpty) {
      AppToast.warning(
        context,
        title: 'Chưa chọn thiết bị',
        description: 'Vui lòng chọn ít nhất một thiết bị',
      );
      return;
    }
    showDialog(
      context: context,
      builder: (ctx) => AssignGroupDialog(
        deviceIds: deviceIds,
        groupRepository: getIt<DeviceGroupRepository>(),
        onAssign: (groupGuid) {
          context.read<DeviceBloc>().add(DeviceAssignGroupRequested(
                deviceIds: deviceIds,
                groupGuid: groupGuid,
              ));
          setState(() => _selectedDeviceIds.clear());
        },
      ),
    );
  }

  void _confirmDelete(BuildContext context, List<String> deviceIds) {
    if (deviceIds.isEmpty) return;
    final colors = AppColors.of(context);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: colors.border)),
        title: Row(
          children: [
            Icon(Icons.warning_amber_rounded,
                color: colors.danger, size: 20),
            const SizedBox(width: 8),
            Text(
              'Xác nhận xóa (${deviceIds.length} thiết bị)',
              style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w500),
            ),
          ],
        ),
        content: Text(
          deviceIds.length == 1
              ? 'Bạn có chắc chắn muốn xóa thiết bị ID "${deviceIds.first}" khỏi hệ thống?'
              : 'Bạn có chắc chắn muốn xóa ${deviceIds.length} thiết bị đã chọn khỏi hệ thống?',
          style: TextStyle(color: colors.textSecondary, fontSize: 13),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Hủy'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () {
              Navigator.of(ctx).pop();
              context
                  .read<DeviceBloc>()
                  .add(DeviceDeleteRequested(deviceIds: deviceIds));
              setState(() => _selectedDeviceIds.clear());
            },
            child: const Text('Xác nhận xóa'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final authState = context.watch<AuthBloc>().state;
    final isAdmin =
        authState is AuthAuthenticated ? authState.userInfo.isAdmin : false;
    final canControl = authState is AuthAuthenticated
        ? authState.userInfo.hasPermission(AppPermissions.devicesControl)
        : false;

    return BlocProvider(
      create: (context) =>
          DeviceBloc(getIt())..add(DeviceFetchRequested(pageSize: _pageSize)),
      child: Builder(
        builder: (context) {
          final isDesktop = context.isDesktop;
          final showBindingInHeader =
              isDesktop && MediaQuery.sizeOf(context).width >= 1180;

          final header = ResponsivePageHeader(
            title: 'Quản lý Thiết bị',
            subtitle:
                'Danh sách máy trạm, cấu hình phần cứng, mạng & trạng thái kết nối realtime',
            titleFontSize: 22,
            actions: [
              if (showBindingInHeader) ...[
                _buildBindingCard(context, canControl, compact: true),
                const SizedBox(width: 8),
              ],
              IconButton(
                icon: Icon(Icons.refresh_rounded, color: colors.textSecondary),
                tooltip: 'Làm mới',
                onPressed: () {
                  _loadGroups();
                  _loadVersions();
                  _triggerSearch(context);
                },
              ),
            ],
          );
          final body = BlocConsumer<DeviceBloc, DeviceState>(
            listener: (context, state) {
              if (state is DeviceLoaded && state.actionMessage != null) {
                AppToast.success(
                  context,
                  title: 'Thành công',
                  description: state.actionMessage!,
                );
              }
            },
            builder: (context, state) {
              if (state is DeviceLoading) {
                return Center(
                  child: CircularProgressIndicator(color: colors.primary),
                );
              }

              if (state is DeviceError) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline_rounded,
                          size: 48, color: AppColors.danger),
                      const SizedBox(height: 12),
                      Text(state.message,
                          style: TextStyle(color: colors.textSecondary)),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: () => _triggerSearch(context),
                        child: const Text('Thử lại'),
                      ),
                    ],
                  ),
                );
              }

              if (state is DeviceLoaded) {
                return Column(
                  children: [
                    Expanded(
                      child: AdaptiveDataView<DeviceModel>(
                        items: state.devices,
                        onRefresh: () async => _triggerSearch(context),
                        cardBuilder: (ctx, idx) {
                          final dev = state.devices[idx];
                          return DeviceMobileCard(
                            device: dev,
                            isAdmin: isAdmin,
                            canControl: canControl,
                            onConnect: () => _connectDevice(dev),
                            onWakeOnLan: () => _wakeOnLan(context, dev),
                            onPowerAction: () =>
                                _handlePowerAction(context, dev),
                            onDetail: () => _showDetail(dev),
                            onEditNote: () => _editNote(dev),
                            onAssignGroup: () => _openAssignGroupDialog(
                                context, [dev.deviceCode]),
                            onDelete: () =>
                                _confirmDelete(context, [dev.deviceCode]),
                          );
                        },
                        tableBuilder: (_) => DeviceDesktopTable(
                          devices: state.devices,
                          isAdmin: isAdmin,
                          canControl: canControl,
                          selectedDeviceIds: _selectedDeviceIds,
                          onToggleSelect: (id, selected) {
                            setState(() {
                              if (selected) {
                                _selectedDeviceIds.add(id);
                              } else {
                                _selectedDeviceIds.remove(id);
                              }
                            });
                          },
                          onToggleSelectAll: (allSelected) {
                            setState(() {
                              if (allSelected) {
                                _selectedDeviceIds.addAll(
                                    state.devices.map((d) => d.deviceCode));
                              } else {
                                _selectedDeviceIds.clear();
                              }
                            });
                          },
                          onConnect: _connectDevice,
                          onWakeOnLan: (dev) => _wakeOnLan(context, dev),
                          onPowerAction: (dev) =>
                              _handlePowerAction(context, dev),
                          onDetail: _showDetail,
                          onEditNote: _editNote,
                          onAssignGroup: (dev) =>
                              _openAssignGroupDialog(context, [dev.deviceCode]),
                          onDelete: (dev) =>
                              _confirmDelete(context, [dev.deviceCode]),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _buildPaginationFooter(context, state, colors),
                  ],
                );
              }

              return const SizedBox.shrink();
            },
          );
          final controls = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header,
              const SizedBox(height: 4),
              _buildFilterToolbar(context, isDesktop, colors),
              const SizedBox(height: 12),
              if (!showBindingInHeader)
                _buildBindingCard(context, canControl, compact: false),
              if (isAdmin && _selectedDeviceIds.isNotEmpty) ...[
                _buildBatchActionBar(context, colors),
                const SizedBox(height: 12),
              ],
            ],
          );
          return Scaffold(
            backgroundColor: Colors.transparent,
            body: Padding(
              padding: EdgeInsets.all(isDesktop ? 24 : 12),
              child: isDesktop
                  ? Column(children: [controls, Expanded(child: body)])
                  : CustomScrollView(slivers: [
                      SliverToBoxAdapter(child: controls),
                      SliverToolbarFill(toolbarExtent: 0, child: body),
                    ]),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBindingCard(
    BuildContext context,
    bool canControl, {
    required bool compact,
  }) {
    return UserDeviceBindingCard(
      compact: compact,
      canControl: canControl,
      onConnectDevice: (code) => ConnectOptionDialog.show(
        context,
        DeviceModel(
          id: 0,
          deviceCode: code,
          hostname: code,
          username: '',
          os: 'Windows',
          memory: '',
          cpu: '',
          version: '',
          status: 1,
          disabled: false,
          isOnline: true,
          conns: 0,
          ip: '',
          groupName: '',
          groupGuid: '',
          hardwareInfo: '',
          networkInfo: '',
          createdAt: '',
          updatedAt: '',
        ),
      ),
    );
  }

  Widget _buildFilterToolbar(
      BuildContext context, bool isDesktop, AppColorPalette colors) {
    final searchField = SizedBox(
      width: isDesktop ? 240 : double.infinity,
      child: TextField(
        controller: _searchController,
        style: TextStyle(color: colors.textPrimary),
        decoration: InputDecoration(
          hintText: 'Tìm tên máy, ID, người dùng, IP',
          prefixIcon:
              Icon(Icons.search_rounded, size: 18, color: colors.textMuted),
          suffixIcon: _searchController.text.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.clear_rounded, size: 16),
                  onPressed: () {
                    _searchController.clear();
                    _triggerSearch(context);
                  },
                )
              : null,
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
        onSubmitted: (_) => _triggerSearch(context),
      ),
    );

    final groupFilter = AppDropdown<AppDropdownItem<String>>.search(
      width: 175,
      items: [
        const AppDropdownItem<String>(value: '', label: 'Tất cả nhóm'),
        const AppDropdownItem<String>(
            value: 'null', label: 'Chưa gán nhóm (Mặc định)'),
        ..._groups.map((g) => AppDropdownItem<String>(
              value: g.guid,
              label: g.name,
              icon: Icons.folder_rounded,
            )),
      ],
      initialItem: [
        const AppDropdownItem<String>(value: '', label: 'Tất cả nhóm'),
        const AppDropdownItem<String>(
            value: 'null', label: 'Chưa gán nhóm (Mặc định)'),
        ..._groups.map((g) => AppDropdownItem<String>(
              value: g.guid,
              label: g.name,
              icon: Icons.folder_rounded,
            )),
      ].firstWhere(
        (item) => item.value == _selectedGroupGuid,
        orElse: () =>
            const AppDropdownItem<String>(value: '', label: 'Tất cả nhóm'),
      ),
      onChanged: (val) {
        setState(() => _selectedGroupGuid = val?.value ?? '');
        _triggerSearch(context);
      },
    );

    final statusFilter = AppDropdown<AppDropdownItem<String>>(
      width: 165,
      items: const [
        AppDropdownItem<String>(value: '', label: 'Tất cả trạng thái'),
        AppDropdownItem<String>(value: 'online', label: 'Trực tuyến (Online)'),
        AppDropdownItem<String>(
            value: 'offline', label: 'Ngoại tuyến (Offline)'),
        AppDropdownItem<String>(value: 'disabled', label: 'Đã vô hiệu hóa'),
      ],
      initialItem: const [
        AppDropdownItem<String>(value: '', label: 'Tất cả trạng thái'),
        AppDropdownItem<String>(value: 'online', label: 'Trực tuyến (Online)'),
        AppDropdownItem<String>(
            value: 'offline', label: 'Ngoại tuyến (Offline)'),
        AppDropdownItem<String>(value: 'disabled', label: 'Đã vô hiệu hóa'),
      ].firstWhere(
        (item) => item.value == _selectedStatus,
        orElse: () => const AppDropdownItem<String>(
            value: '', label: 'Tất cả trạng thái'),
      ),
      onChanged: (val) {
        setState(() => _selectedStatus = val?.value ?? '');
        _triggerSearch(context);
      },
    );

    final versionFilter = AppDropdown<AppDropdownItem<String>>.search(
      width: 165,
      items: [
        const AppDropdownItem<String>(value: '', label: 'Tất cả phiên bản'),
        ..._versions.map((v) => AppDropdownItem<String>(
              value: v,
              label: 'Client v$v',
              icon: Icons.tag_rounded,
            )),
        const AppDropdownItem<String>(
          value: 'unknown',
          label: 'Không xác định',
          icon: Icons.help_outline_rounded,
        ),
      ],
      initialItem: [
        const AppDropdownItem<String>(value: '', label: 'Tất cả phiên bản'),
        ..._versions.map((v) => AppDropdownItem<String>(
              value: v,
              label: 'Client v$v',
              icon: Icons.tag_rounded,
            )),
        const AppDropdownItem<String>(
          value: 'unknown',
          label: 'Không xác định',
          icon: Icons.help_outline_rounded,
        ),
      ].firstWhere(
        (item) => item.value == _selectedVersion,
        orElse: () =>
            const AppDropdownItem<String>(value: '', label: 'Tất cả phiên bản'),
      ),
      onChanged: (val) {
        setState(() => _selectedVersion = val?.value ?? '');
        _triggerSearch(context);
      },
    );

    final vipFilter = AppDropdown<AppDropdownItem<String>>(
      width: 155,
      items: const [
        AppDropdownItem<String>(value: 'all', label: 'Tất cả thiết bị'),
        AppDropdownItem<String>(value: 'vip', label: 'Thiết bị VIP'),
        AppDropdownItem<String>(value: 'normal', label: 'Thiết bị thường'),
      ],
      initialItem: const [
        AppDropdownItem<String>(value: 'all', label: 'Tất cả thiết bị'),
        AppDropdownItem<String>(value: 'vip', label: 'Thiết bị VIP'),
        AppDropdownItem<String>(value: 'normal', label: 'Thiết bị thường'),
      ].firstWhere(
        (item) => item.value == _selectedVip,
        orElse: () => const AppDropdownItem<String>(
            value: 'all', label: 'Tất cả thiết bị'),
      ),
      onChanged: (val) {
        setState(() => _selectedVip = val?.value ?? 'all');
        _triggerSearch(context);
      },
    );

    final sortFilter = AppDropdown<AppDropdownItem<String>>(
      width: 195,
      items: const [
        AppDropdownItem<String>(
          value: 'default',
          label: 'Mặc định (Online trước)',
          icon: Icons.sort_rounded,
        ),
        AppDropdownItem<String>(
          value: 'name_asc',
          label: 'Tên máy (A → Z)',
          icon: Icons.sort_by_alpha_rounded,
        ),
        AppDropdownItem<String>(
          value: 'name_desc',
          label: 'Tên máy (Z → A)',
          icon: Icons.sort_by_alpha_rounded,
        ),
        AppDropdownItem<String>(
          value: 'id_asc',
          label: 'Mã thiết bị (Tăng dần)',
          icon: Icons.arrow_upward_rounded,
        ),
        AppDropdownItem<String>(
          value: 'id_desc',
          label: 'Mã thiết bị (Giảm dần)',
          icon: Icons.arrow_downward_rounded,
        ),
        AppDropdownItem<String>(
          value: 'recent',
          label: 'Cập nhật mới nhất',
          icon: Icons.access_time_rounded,
        ),
        AppDropdownItem<String>(
          value: 'oldest',
          label: 'Cũ nhất',
          icon: Icons.history_rounded,
        ),
      ],
      initialItem: const [
        AppDropdownItem<String>(
            value: 'default', label: 'Mặc định (Online trước)'),
        AppDropdownItem<String>(value: 'name_asc', label: 'Tên máy (A → Z)'),
        AppDropdownItem<String>(value: 'name_desc', label: 'Tên máy (Z → A)'),
        AppDropdownItem<String>(
            value: 'id_asc', label: 'Mã thiết bị (Tăng dần)'),
        AppDropdownItem<String>(
            value: 'id_desc', label: 'Mã thiết bị (Giảm dần)'),
        AppDropdownItem<String>(value: 'recent', label: 'Cập nhật mới nhất'),
        AppDropdownItem<String>(value: 'oldest', label: 'Cũ nhất'),
      ].firstWhere(
        (item) => item.value == _selectedSort,
        orElse: () => const AppDropdownItem<String>(
            value: 'default', label: 'Mặc định (Online trước)'),
      ),
      onChanged: (val) {
        setState(() => _selectedSort = val?.value ?? 'default');
        _triggerSearch(context);
      },
    );

    final searchButton = ElevatedButton.icon(
      icon: const Icon(Icons.search_rounded, size: 16),
      label: const Text('Tìm kiếm'),
      style: ElevatedButton.styleFrom(
        backgroundColor: colors.primary,
        foregroundColor: colors.primaryButtonText,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      ),
      onPressed: () => _triggerSearch(context),
    );

    final resetButton = OutlinedButton.icon(
      icon: const Icon(Icons.refresh_rounded, size: 16),
      label: const Text('Đặt lại'),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      ),
      onPressed: () => _resetFilters(context),
    );

    const gap = SizedBox(width: 10);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        border: Border.all(color: colors.border),
      ),
      child: isDesktop
          ? Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                searchField,
                groupFilter,
                statusFilter,
                versionFilter,
                vipFilter,
                sortFilter,
                searchButton,
                resetButton,
              ],
            )
          // Phone / tablet: search takes the full width, then the five
          // fixed-width dropdowns scroll sideways instead of stacking
          // into a six-row toolbar.
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: double.infinity, child: searchField),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      groupFilter,
                      gap,
                      statusFilter,
                      gap,
                      versionFilter,
                      gap,
                      vipFilter,
                      gap,
                      sortFilter,
                      gap,
                      searchButton,
                      gap,
                      resetButton,
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildBatchActionBar(BuildContext context, AppColorPalette colors) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        border: Border.all(color: colors.border),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(Icons.check_circle_outline_rounded,
              color: colors.primary, size: 18),
          Text(
            'Đã chọn ${_selectedDeviceIds.length} thiết bị',
            style: TextStyle(
                color: colors.primary,
                fontWeight: FontWeight.w500,
                fontSize: 13,
                fontFeatures: AppDesignTokens.tabular),
          ),
          ElevatedButton.icon(
            icon: const Icon(Icons.power_settings_new_rounded, size: 16),
            label: const Text('Bật nguồn (WOL)'),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.warning,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              textStyle:
                  const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
            ),
            onPressed: () =>
                _confirmBulkWakeOnLan(context, _selectedDeviceIds.toList()),
          ),
          ElevatedButton.icon(
            icon: const Icon(Icons.folder_shared_rounded, size: 16),
            label: const Text('Gán nhóm hàng loạt'),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.warning,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              textStyle:
                  const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            onPressed: () =>
                _openAssignGroupDialog(context, _selectedDeviceIds.toList()),
          ),
          ElevatedButton.icon(
            icon: const Icon(Icons.delete_outline_rounded, size: 16),
            label: const Text('Xóa đã chọn'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              textStyle:
                  const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            onPressed: () =>
                _confirmDelete(context, _selectedDeviceIds.toList()),
          ),
          TextButton(
            onPressed: () => setState(() => _selectedDeviceIds.clear()),
            child: Text('Bỏ chọn',
                style: TextStyle(color: colors.textSecondary, fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _buildPaginationFooter(
      BuildContext context, DeviceLoaded state, AppColorPalette colors) {
    final totalPages = max(1, (state.total / state.pageSize).ceil());
    final fromIdx =
        state.total == 0 ? 0 : (state.currentPage - 1) * state.pageSize + 1;
    final toIdx = min(state.currentPage * state.pageSize, state.total);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        border: Border.all(color: colors.border),
      ),
      child: context.isCompact
          // Phone / tablet: count + page size on one row, navigation below.
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Hiển thị $fromIdx - $toIdx trong tổng số ${state.total} thiết bị',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: colors.textSecondary, fontSize: 12),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _buildPageSizePicker(context, state),
                  ],
                ),
                const SizedBox(height: 4),
                Center(child: _buildPageNav(context, state, totalPages)),
              ],
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Text(
                      'Hiển thị $fromIdx - $toIdx trong tổng số ${state.total} thiết bị',
                      style:
                          TextStyle(color: colors.textSecondary, fontSize: 13),
                    ),
                    const SizedBox(width: 16),
                    Text('Số dòng:',
                        style:
                            TextStyle(color: colors.textMuted, fontSize: 12)),
                    const SizedBox(width: 6),
                    _buildPageSizePicker(context, state),
                  ],
                ),
                _buildPageNav(context, state, totalPages),
              ],
            ),
    );
  }

  Widget _buildPageSizePicker(BuildContext context, DeviceLoaded state) {
    return AppDropdown<AppDropdownItem<int>>.compact(
      width: 125,
      items: const [
        AppDropdownItem<int>(value: 10, label: '10 / trang'),
        AppDropdownItem<int>(value: 20, label: '20 / trang'),
        AppDropdownItem<int>(value: 50, label: '50 / trang'),
        AppDropdownItem<int>(value: 100, label: '100 / trang'),
      ],
      initialItem: const [
        AppDropdownItem<int>(value: 10, label: '10 / trang'),
        AppDropdownItem<int>(value: 20, label: '20 / trang'),
        AppDropdownItem<int>(value: 50, label: '50 / trang'),
        AppDropdownItem<int>(value: 100, label: '100 / trang'),
      ].firstWhere(
        (item) => item.value == _pageSize,
        orElse: () =>
            const AppDropdownItem<int>(value: 10, label: '10 / trang'),
      ),
      onChanged: (item) {
        if (item != null && item.value != _pageSize) {
          setState(() => _pageSize = item.value);
          context.read<DeviceBloc>().add(DeviceFetchRequested(
                page: 1,
                pageSize: item.value,
                keyword: state.keyword,
                groupGuid: state.selectedGroupGuid,
                status: state.selectedStatus,
              ));
        }
      },
    );
  }

  Widget _buildPageNav(
      BuildContext context, DeviceLoaded state, int totalPages) {
    void go(int page) => context.read<DeviceBloc>().add(
          DeviceFetchRequested(
            page: page,
            pageSize: state.pageSize,
            keyword: state.keyword,
            groupGuid: state.selectedGroupGuid,
            status: state.selectedStatus,
          ),
        );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!context.isPhone)
          IconButton(
            icon: const Icon(Icons.first_page_rounded, size: 20),
            tooltip: 'Trang đầu',
            onPressed: state.currentPage > 1 ? () => go(1) : null,
          ),
        IconButton(
          icon: const Icon(Icons.chevron_left_rounded, size: 20),
          tooltip: 'Trang trước',
          onPressed:
              state.currentPage > 1 ? () => go(state.currentPage - 1) : null,
        ),
        Flexible(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8.0),
            child: Text(
              'Trang ${state.currentPage} / $totalPages',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: AppColors.of(context).textPrimary,
                  fontWeight: FontWeight.w500,
                  fontSize: 13,
                  fontFeatures: AppDesignTokens.tabular),
            ),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.chevron_right_rounded, size: 20),
          tooltip: 'Trang sau',
          onPressed: state.currentPage < totalPages
              ? () => go(state.currentPage + 1)
              : null,
        ),
        if (!context.isPhone)
          IconButton(
            icon: const Icon(Icons.last_page_rounded, size: 20),
            tooltip: 'Trang cuối',
            onPressed:
                state.currentPage < totalPages ? () => go(totalPages) : null,
          ),
      ],
    );
  }
}

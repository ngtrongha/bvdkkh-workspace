// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/security/app_permissions.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/online_pulse_badge.dart';
import '../../../../shared/widgets/os_icon.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../data/models/device_model.dart';
import '../../data/repositories/device_repository.dart';
import '../bloc/device_bloc.dart';
import 'vip_access_section.dart';

class DeviceDetailDialog extends StatefulWidget {
  final DeviceModel device;
  final VoidCallback onConnect;

  const DeviceDetailDialog({
    super.key,
    required this.device,
    required this.onConnect,
  });

  static Future<void> show(BuildContext context, DeviceModel device,
      {required VoidCallback onConnect}) {
    return showDialog(
      context: context,
      builder: (ctx) =>
          DeviceDetailDialog(device: device, onConnect: onConnect),
    );
  }

  @override
  State<DeviceDetailDialog> createState() => _DeviceDetailDialogState();
}

class _DeviceDetailDialogState extends State<DeviceDetailDialog>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  late TextEditingController _noteController;
  bool _isEditingNote = false;
  late String _currentNote;

  bool _isCurrentUserSuperAdmin = false;
  bool _isCurrentUserAdmin = false;
  bool _canControlDevices = false;

  @override
  void initState() {
    super.initState();
    final authState = context.read<AuthBloc>().state;
    if (authState is AuthAuthenticated) {
      _isCurrentUserAdmin =
          authState.userInfo.hasPermission(AppPermissions.devicesVipManage) ||
              authState.userInfo.hasPermission(AppPermissions.deviceGroupsManage);
      _isCurrentUserSuperAdmin =
          authState.userInfo.hasPermission(AppPermissions.devicesVipManage);
      _canControlDevices =
          authState.userInfo.hasPermission(AppPermissions.devicesControl);
    }
    _tabController =
        TabController(length: _isCurrentUserAdmin ? 4 : 3, vsync: this);
    _currentNote = widget.device.note;
    _noteController = TextEditingController(text: _currentNote);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _saveNote() {
    final newNote = _noteController.text.trim();
    setState(() {
      _currentNote = newNote;
      _isEditingNote = false;
    });
    context.read<DeviceBloc>().add(DeviceNoteUpdated(
          deviceCode: widget.device.deviceCode,
          note: newNote,
        ));
    AppToast.success(
      context,
      title: 'Đã cập nhật',
      description: 'Đã cập nhật ghi chú thiết bị',
    );
  }

  void _sendWol([String? specificMac]) {
    final repo = getIt<DeviceRepository>();
    AppToast.info(
      context,
      title: 'Đang gửi tín hiệu WOL',
      description:
          'Đang phát gói tin Magic Packet tới thiết bị ${widget.device.hostname.isNotEmpty ? widget.device.hostname : widget.device.deviceCode}...',
      autoCloseDuration: const Duration(seconds: 2),
    );
    repo
        .wakeOnLan(widget.device.deviceCode, customMac: specificMac)
        .then((res) {
      if (!mounted) return;
      if (res['success'] == true) {
        final macCount = (res['macs'] as List?)?.length ?? 1;
        AppToast.success(
          context,
          title: 'Đã phát tín hiệu WOL',
          description:
              'Đã phát Magic Packet tới $macCount địa chỉ MAC của thiết bị',
        );
      } else {
        AppToast.error(
          context,
          title: 'Lỗi gửi WOL',
          description:
              res['message']?.toString() ?? 'Không thể gửi gói tin WOL',
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final dev = widget.device;

    return Dialog(
      backgroundColor: colors.surface,
      insetPadding:
          context.isCompact ? const EdgeInsets.all(8) : const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.border),
      ),
      child: Container(
        // Fixed 740x620 cannot fit a phone; stretch to the viewport instead.
        width: context.isCompact ? double.infinity : 740,
        height: context.isCompact
            ? MediaQuery.sizeOf(context).height * 0.94
            : 620,
        padding:
            context.isCompact ? const EdgeInsets.all(14) : const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(
              children: [
                OsIcon(os: dev.os, size: 32),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (dev.isVip) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              margin: const EdgeInsets.only(right: 8),
                              decoration: BoxDecoration(
                                color: (dev.isAccessible
                                        ? colors.warning
                                        : colors.danger)
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: dev.isAccessible
                                      ? colors.warning
                                      : colors.danger,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    dev.isAccessible
                                        ? Icons.lock_open_rounded
                                        : Icons.lock_rounded,
                                    size: 12,
                                    color: dev.isAccessible
                                        ? colors.warning
                                        : colors.danger,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    'VIP',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                      color: dev.isAccessible
                                          ? colors.warning
                                          : colors.danger,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          Flexible(
                            child: Text(
                              dev.hasValidHostname
                                  ? dev.hostname
                                  : (dev.username.isNotEmpty
                                      ? dev.username
                                      : (dev.note.isNotEmpty
                                          ? dev.note
                                          : 'Chưa đặt tên')),
                              style: TextStyle(
                                color: colors.textPrimary,
                                fontSize: 18,
                                fontWeight: FontWeight.w500,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          OnlinePulseBadge(isOnline: dev.isOnline),
                          const SizedBox(width: 6),
                          Text(
                            dev.isOnline
                                ? 'Đang trực tuyến (Online)'
                                : 'Ngoại tuyến (Offline)',
                            style: TextStyle(
                              color: dev.isOnline
                                  ? colors.success
                                  : colors.textMuted,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          if (dev.version.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: colors.surfaceDark,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: colors.border),
                              ),
                              child: Text('v${dev.version}',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: colors.textSecondary)),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, color: colors.textSecondary),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Tab Bar
            TabBar(
              controller: _tabController,
              indicatorColor: colors.primary,
              labelColor: colors.primary,
              unselectedLabelColor: colors.textSecondary,
              tabs: [
                const Tab(
                    icon: Icon(Icons.info_outline_rounded, size: 18),
                    text: 'Thông tin chung'),
                const Tab(
                    icon: Icon(Icons.memory_rounded, size: 18),
                    text: 'Phần cứng & Ổ đĩa'),
                const Tab(
                    icon: Icon(Icons.lan_rounded, size: 18),
                    text: 'Mạng & Địa chỉ IP'),
                if (_isCurrentUserAdmin)
                  const Tab(
                      icon: Icon(Icons.security_rounded, size: 18),
                      text: 'Bảo mật & VIP'),
              ],
            ),
            const SizedBox(height: 12),

            // Tab Content
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildGeneralTab(dev, colors),
                  _buildHardwareTab(dev, colors),
                  _buildNetworkTab(dev, colors),
                  if (_isCurrentUserAdmin) _buildVipTab(dev, colors),
                ],
              ),
            ),

            Divider(color: colors.border, height: 24),

            // Actions
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (_canControlDevices && dev.isAccessible) ...[
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFF59E0B),
                      side: BorderSide(
                          color: const Color(0xFFF59E0B).withValues(alpha: 0.6)),
                    ),
                    icon: const Icon(Icons.power_settings_new_rounded, size: 18),
                    label: const Text('Bật nguồn (WOL)'),
                    onPressed: () => _sendWol(),
                  ),
                  const SizedBox(width: 12),
                ],
                OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Đóng'),
                ),
                const SizedBox(width: 12),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: (!_canControlDevices || !dev.isAccessible)
                        ? Colors.grey.withValues(alpha: 0.25)
                        : colors.primary,
                    foregroundColor: (!_canControlDevices || !dev.isAccessible)
                        ? colors.textMuted
                        : colors.primaryButtonText,
                  ),
                  icon: Icon(
                    (!_canControlDevices || !dev.isAccessible)
                        ? Icons.lock_rounded
                        : Icons.play_arrow_rounded,
                    size: 20,
                  ),
                  label: Text(!_canControlDevices
                      ? 'Không có quyền điều khiển'
                      : (!dev.isAccessible
                          ? 'VIP Khóa (Không có quyền)'
                          : 'Kết nối điều khiển')),
                  onPressed:
                      (dev.isOnline && _canControlDevices && dev.isAccessible)
                          ? () {
                              Navigator.of(context).pop();
                              widget.onConnect();
                            }
                          : null,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGeneralTab(DeviceModel dev, AppColorPalette colors) {
    final osDetail = dev.osDetail;
    final sys = dev.systemInfo;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          _buildInfoRow('Mã thiết bị', dev.deviceCode, colors, copyable: true),
          _buildInfoRow(
              'Tên máy tính (Hostname)',
              dev.hasValidHostname
                  ? dev.hostname
                  : (dev.hostname.isNotEmpty
                      ? '${dev.hostname} (Chưa nhận diện)'
                      : '—'),
              colors),
          _buildInfoRow('Người dùng (Username)',
              dev.username.isNotEmpty ? dev.username : '—', colors),
          if (sys != null &&
              sys['Domain'] != null &&
              sys['Domain'].toString().isNotEmpty)
            _buildInfoRow(
                sys['PartOfDomain'] == true ? 'Domain (Miền)' : 'Workgroup',
                sys['Domain'].toString(),
                colors),
          if (sys != null &&
              sys['ChassisType'] != null &&
              sys['ChassisType'].toString().isNotEmpty)
            _buildInfoRow(
                'Kiểu dáng máy (Chassis)', sys['ChassisType'].toString(), colors),
          _buildInfoRow('Hệ điều hành (OS)', dev.displayOs, colors),
          if (osDetail != null) ...[
            if (osDetail['BuildNumber'] != null &&
                osDetail['BuildNumber'].toString().isNotEmpty)
              _buildInfoRow(
                  'Bản dựng Windows (Build)',
                  'Build ${osDetail['BuildNumber']} (${osDetail['OSArchitecture'] ?? ''})'
                      .trim(),
                  colors),
            if (osDetail['InstallDate'] != null &&
                osDetail['InstallDate'].toString().isNotEmpty)
              _buildInfoRow('Ngày cài đặt OS',
                  osDetail['InstallDate'].toString(), colors),
            if (osDetail['Uptime'] != null &&
                osDetail['Uptime'].toString().isNotEmpty)
              _buildInfoRow('Thời gian chạy (Uptime)',
                  osDetail['Uptime'].toString(), colors),
            if (osDetail['WindowsSerial'] != null &&
                osDetail['WindowsSerial'].toString().isNotEmpty)
              _buildInfoRow('Số Seri Windows',
                  osDetail['WindowsSerial'].toString(), colors,
                  copyable: true),
          ],
          _buildInfoRow(
              'Bộ vi xử lý (CPU)', dev.cpu.isNotEmpty ? dev.cpu : '—', colors),
          _buildInfoRow(
              'Bộ nhớ RAM', dev.memory.isNotEmpty ? dev.memory : '—', colors),
          _buildInfoRow('Phiên bản Client',
              dev.version.isNotEmpty ? dev.version : '—', colors),
          _buildInfoRow('Địa chỉ IP chính',
              dev.displayIp.isNotEmpty ? dev.displayIp : '—', colors,
              copyable: dev.displayIp.isNotEmpty),
          _buildInfoRow(
              'Nhóm thiết bị',
              dev.groupName.isNotEmpty
                  ? dev.groupName
                  : 'Chưa gán nhóm (Mặc định)',
              colors),
          _buildInfoRow('Lần cập nhật cuối',
              dev.updatedAt.isNotEmpty ? dev.updatedAt : '—', colors),
          _buildInfoRow('Ngày đăng ký',
              dev.createdAt.isNotEmpty ? dev.createdAt : '—', colors),
          const SizedBox(height: 12),
          Divider(color: colors.border, height: 1),
          const SizedBox(height: 12),
          // Interactive Note Section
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
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.edit_note_rounded,
                            color: colors.primary, size: 20),
                        const SizedBox(width: 8),
                        Text(
                          'Ghi chú thiết bị (Vị trí / Phòng ban / Người dùng)',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    if (_isCurrentUserAdmin) ...[
                      if (_isEditingNote) ...[
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(
                              style: TextButton.styleFrom(
                                foregroundColor: colors.textSecondary,
                                visualDensity: VisualDensity.compact,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              onPressed: () => setState(() {
                                _isEditingNote = false;
                                _noteController.text = _currentNote;
                              }),
                              child: const Text('Hủy'),
                            ),
                            const SizedBox(width: 4),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: colors.primary,
                                foregroundColor: colors.primaryButtonText,
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4),
                              ),
                              icon: const Icon(Icons.check_rounded, size: 14),
                              label: const Text('Lưu',
                                  style: TextStyle(fontSize: 12)),
                              onPressed: _saveNote,
                            ),
                          ],
                        ),
                      ] else ...[
                        IconButton(
                          icon: Icon(Icons.edit_outlined,
                              size: 16, color: colors.primary),
                          tooltip: 'Sửa ghi chú',
                          onPressed: () => setState(() => _isEditingNote = true),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                      ],
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                if (_isCurrentUserAdmin && _isEditingNote) ...[
                  TextField(
                    controller: _noteController,
                    maxLines: 3,
                    minLines: 2,
                    autofocus: true,
                    style: TextStyle(fontSize: 13, color: colors.textPrimary),
                    decoration: InputDecoration(
                      hintText:
                          'Nhập ghi chú thiết bị (ví dụ: Phòng Kế toán - Tầng 2, Máy in, BS Tuấn)...',
                      hintStyle:
                          TextStyle(fontSize: 12, color: colors.textMuted),
                      isDense: true,
                      filled: true,
                      fillColor: colors.surface,
                      contentPadding: const EdgeInsets.all(10),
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
                        borderSide:
                            BorderSide(color: colors.primary, width: 1.5),
                      ),
                    ),
                  ),
                ] else ...[
                  if (_isCurrentUserAdmin)
                    InkWell(
                      onTap: () => setState(() => _isEditingNote = true),
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          _currentNote.isNotEmpty
                              ? _currentNote
                              : 'Chưa có ghi chú. Nhấp vào đây hoặc biểu tượng cây bút để thêm ghi chú.',
                          style: TextStyle(
                            color: _currentNote.isNotEmpty
                                ? colors.textPrimary
                                : colors.textMuted,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        _currentNote.isNotEmpty
                            ? _currentNote
                            : 'Chưa có ghi chú.',
                        style: TextStyle(
                          color: _currentNote.isNotEmpty
                              ? colors.textPrimary
                              : colors.textMuted,
                          fontSize: 13,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Dual Principal Ed25519 Authentication Status Banner
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: (dev.isVip && !dev.isAccessible)
                  ? colors.danger.withValues(alpha: 0.08)
                  : colors.surfaceDark,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: (dev.isVip && !dev.isAccessible)
                    ? colors.danger.withValues(alpha: 0.3)
                    : colors.border,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  (dev.isVip && !dev.isAccessible)
                      ? Icons.lock_rounded
                      : Icons.verified_user_rounded,
                  color: (dev.isVip && !dev.isAccessible)
                      ? colors.danger
                      : colors.primary,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        (dev.isVip && !dev.isAccessible)
                            ? 'Thiết bị VIP bị khóa quyền truy cập'
                            : 'Xác thực Dual Principal (Ed25519 JWT + E2EE)',
                        style: TextStyle(
                          color: (dev.isVip && !dev.isAccessible)
                              ? colors.danger
                              : colors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        (dev.isVip && !dev.isAccessible)
                            ? 'Cần có trong VIP Allowlist hoặc quyền devices:vip_override để kết nối.'
                            : 'Mật khẩu tĩnh đã được loại bỏ. Kết nối sử dụng Relay JWT 60 giây ký bằng Ed25519 và mã hóa đầu cuối X25519.',
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHardwareTab(DeviceModel dev, AppColorPalette colors) {
    final disks = dev.disks;
    final peripherals = dev.peripherals;
    final hw = dev.parsedHardwareInfo;
    final mb = dev.motherboard;
    final bios = dev.bios;
    final sys = dev.systemInfo;
    final cpu = dev.cpuDetails;
    final ramModules = dev.ramModules;
    final storageDrives = dev.storageDrives;
    final monitors = dev.monitors;
    final gpus = dev.gpus;
    final printers = dev.printers;
    final usbDevices = dev.usbDevices;
    final soundDevices = dev.soundDevices;
    final comPorts = dev.comPorts;
    final battery = dev.battery;
    final antivirus = dev.antivirus;

    if (disks.isEmpty &&
        peripherals.isEmpty &&
        hw == null &&
        mb == null &&
        cpu == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.pie_chart_outline_rounded,
                size: 40, color: colors.textMuted),
            const SizedBox(height: 8),
            Text(
              dev.memory.isNotEmpty || dev.cpu.isNotEmpty
                  ? 'CPU: ${dev.cpu.isNotEmpty ? dev.cpu : "N/A"} | RAM: ${dev.memory.isNotEmpty ? dev.memory : "N/A"}'
                  : 'Chưa có dữ liệu phần cứng chi tiết gửi từ máy trạm.',
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Bo mạch chủ & BIOS
          if (mb != null || bios != null || sys != null) ...[
            _buildHardwareSectionTitle('Bo mạch chủ & BIOS (Motherboard)',
                Icons.developer_board_rounded, colors),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.surfaceDark,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.border),
              ),
              child: Column(
                children: [
                  if (mb != null) ...[
                    _buildInfoRow(
                        'Nhà sản xuất Mainboard',
                        mb['Manufacturer']?.toString() ?? '—',
                        colors),
                    _buildInfoRow(
                        'Model Mainboard',
                        mb['Product']?.toString() ?? '—',
                        colors,
                        copyable: true),
                    _buildInfoRow(
                        'Số seri Mainboard',
                        mb['SerialNumber']?.toString() ?? '—',
                        colors,
                        copyable: true),
                    if (mb['Version'] != null &&
                        mb['Version'].toString().isNotEmpty)
                      _buildInfoRow('Phiên bản phần cứng',
                          mb['Version'].toString(), colors),
                  ],
                  if (bios != null) ...[
                    _buildInfoRow(
                        'Phiên bản BIOS',
                        '${bios['Manufacturer'] ?? ""} ${bios['Version'] ?? ""}'
                            .trim(),
                        colors),
                    if (bios['SerialNumber'] != null &&
                        bios['SerialNumber'].toString().isNotEmpty)
                      _buildInfoRow('Số seri BIOS',
                          bios['SerialNumber'].toString(), colors,
                          copyable: true),
                    if (bios['ReleaseDate'] != null &&
                        bios['ReleaseDate'].toString().isNotEmpty)
                      _buildInfoRow('Ngày phát hành BIOS',
                          bios['ReleaseDate'].toString(), colors),
                  ],
                  if (sys != null) ...[
                    _buildInfoRow(
                        'Model máy / Hệ thống',
                        '${sys['Manufacturer'] ?? ""} ${sys['Model'] ?? ""}'
                            .trim(),
                        colors),
                    if (sys['UUID'] != null &&
                        sys['UUID'].toString().isNotEmpty)
                      _buildInfoRow('UUID hệ thống', sys['UUID'].toString(),
                          colors,
                          copyable: true),
                    if (sys['AssetTag'] != null &&
                        sys['AssetTag'].toString().isNotEmpty)
                      _buildInfoRow('Mã tài sản (Asset Tag)',
                          sys['AssetTag'].toString(), colors,
                          copyable: true),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // 2. Bộ vi xử lý chi tiết (CPU)
          if (cpu != null || dev.cpu.isNotEmpty) ...[
            _buildHardwareSectionTitle(
                'Bộ vi xử lý (CPU)', Icons.memory_rounded, colors),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.surfaceDark,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.border),
              ),
              child: Column(
                children: [
                  _buildInfoRow('Tên bộ vi xử lý',
                      cpu?['Name']?.toString() ?? dev.cpu, colors),
                  if (cpu != null) ...[
                    _buildInfoRow(
                        'Số seri CPU',
                        _formatCpuSerial(cpu['SerialNumber']?.toString()),
                        colors,
                        copyable: true),
                    if (cpu['ProcessorId'] != null &&
                        cpu['ProcessorId'].toString().isNotEmpty)
                      _buildInfoRow('Mã Processor ID',
                          cpu['ProcessorId'].toString(), colors,
                          copyable: true),
                    if (cpu['Cores'] != null)
                      _buildInfoRow('Số nhân / Số luồng',
                          '${cpu['Cores']} Nhân (Cores) / ${cpu['Threads'] ?? "—"} Luồng (Threads)',
                          colors),
                    if (cpu['MaxClockSpeed'] != null &&
                        (cpu['MaxClockSpeed'] as num) > 0)
                      _buildInfoRow('Xung nhịp tối đa',
                          '${cpu['MaxClockSpeed']} MHz', colors),
                    if (cpu['Socket'] != null &&
                        cpu['Socket'].toString().isNotEmpty)
                      _buildInfoRow('Socket gắn CPU',
                          cpu['Socket'].toString(), colors),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // 3. Chi tiết từng thanh RAM
          if (ramModules.isNotEmpty) ...[
            _buildHardwareSectionTitle('Chi tiết từng thanh RAM (RAM Modules)',
                Icons.straighten_rounded, colors,
                subtitle:
                    'Tổng cộng: ${dev.memory.isNotEmpty ? dev.memory : "${ramModules.length} thanh"}'),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: colors.border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Table(
                columnWidths: const {
                  0: FlexColumnWidth(1.2),
                  1: FlexColumnWidth(0.8),
                  2: FlexColumnWidth(0.9),
                  3: FlexColumnWidth(1.1),
                  4: FlexColumnWidth(1.3),
                  5: FlexColumnWidth(1.7),
                },
                children: [
                  TableRow(
                    decoration: BoxDecoration(color: colors.surfaceDark),
                    children: [
                      'Vị trí / Khe',
                      'Dung lượng',
                      'Tốc độ',
                      'Hãng SX',
                      'Mã linh kiện',
                      'Số seri'
                    ]
                        .map((t) => Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(t,
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: colors.textSecondary)),
                            ))
                        .toList(),
                  ),
                  ...ramModules.map((r) {
                    final slot = r['DeviceLocator']?.toString() ??
                        r['BankLabel']?.toString() ??
                        'Slot';
                    final cap = r['CapacityGB']?.toString() ?? '—';
                    final speed = r['Speed'] != null && (r['Speed'] as num) > 0
                        ? '${r['Speed']} MHz'
                        : '—';
                    final mfg = r['Manufacturer']?.toString() ?? '—';
                    final part = r['PartNumber']?.toString() ?? '—';
                    final ser = _formatRamSerial(r['SerialNumber']?.toString());

                    return TableRow(
                      children: [
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(slot,
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: colors.textPrimary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text('$cap GB',
                                style: TextStyle(
                                    fontSize: 12, color: colors.primary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(speed,
                                style: TextStyle(
                                    fontSize: 12,
                                    color: colors.textSecondary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(mfg,
                                style: TextStyle(
                                    fontSize: 12,
                                    color: colors.textSecondary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(part,
                                style: TextStyle(
                                    fontSize: 11,
                                    fontFamily: 'monospace',
                                    color: colors.textPrimary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(ser,
                                style: TextStyle(
                                    fontSize: 11,
                                    fontFamily: 'monospace',
                                    color: colors.textPrimary))),
                      ],
                    );
                  }),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // 4. Ổ đĩa vật lý SSD / HDD
          if (storageDrives.isNotEmpty) ...[
            _buildHardwareSectionTitle('Ổ đĩa vật lý (Physical SSD / HDD)',
                Icons.storage_rounded, colors),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: colors.border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Table(
                columnWidths: const {
                  0: FlexColumnWidth(2.0),
                  1: FlexColumnWidth(1.6),
                  2: FlexColumnWidth(1.0),
                  3: FlexColumnWidth(0.9),
                  4: FlexColumnWidth(1.0),
                  5: FlexColumnWidth(0.8),
                },
                children: [
                  TableRow(
                    decoration: BoxDecoration(color: colors.surfaceDark),
                    children: [
                      'Model ổ đĩa',
                      'Số seri',
                      'Dung lượng',
                      'Loại ổ',
                      'Chuẩn giao tiếp',
                      'Trạng thái'
                    ]
                        .map((t) => Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(t,
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: colors.textSecondary)),
                            ))
                        .toList(),
                  ),
                  ...storageDrives.map((d) {
                    final model = d['Model']?.toString() ?? 'Ổ đĩa';
                    final ser = d['SerialNumber']?.toString() ?? '—';
                    final size =
                        d['SizeGB'] != null ? '${d['SizeGB']} GB' : '—';
                    final mType = d['MediaType']?.toString() ?? '—';
                    final iface = d['InterfaceType']?.toString() ?? '—';
                    final status = d['Status']?.toString() ?? 'OK';

                    return TableRow(
                      children: [
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(model,
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: colors.textPrimary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(ser,
                                style: TextStyle(
                                    fontSize: 11,
                                    fontFamily: 'monospace',
                                    color: colors.textPrimary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(size,
                                style: TextStyle(
                                    fontSize: 12, color: colors.primary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(mType,
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: mType.contains('SSD')
                                        ? colors.success
                                        : colors.textSecondary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(iface,
                                style: TextStyle(
                                    fontSize: 12,
                                    color: colors.textSecondary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(status,
                                style: TextStyle(
                                    fontSize: 12,
                                    color: status == 'OK'
                                        ? colors.success
                                        : colors.danger))),
                      ],
                    );
                  }),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // 5. Phân vùng lưu trữ (Logical Disks)
          if (disks.isNotEmpty) ...[
            _buildHardwareSectionTitle('Phân vùng ổ đĩa (Logical Disks)',
                Icons.pie_chart_outline_rounded, colors),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: colors.border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Table(
                columnWidths: const {
                  0: FlexColumnWidth(1.2),
                  1: FlexColumnWidth(1.2),
                  2: FlexColumnWidth(1.2),
                  3: FlexColumnWidth(1.2),
                  4: FlexColumnWidth(2.2),
                },
                children: [
                  TableRow(
                    decoration: BoxDecoration(color: colors.surfaceDark),
                    children: [
                      'Tên ổ',
                      'Mount',
                      'Tổng dung lượng',
                      'Còn trống',
                      'Sử dụng (%)'
                    ]
                        .map((t) => Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(t,
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: colors.textSecondary)),
                            ))
                        .toList(),
                  ),
                  ...disks.map((d) {
                    final name = d['name']?.toString() ?? 'Disk';
                    final mount = d['mount_point']?.toString() ?? '—';
                    final total = (d['total_gb'] as num?)?.toDouble() ?? 0.0;
                    final avail =
                        (d['available_gb'] as num?)?.toDouble() ?? 0.0;
                    final usedPercent = total > 0
                        ? (((total - avail) / total) * 100)
                            .clamp(0, 100)
                            .toDouble()
                        : 0.0;

                    return TableRow(
                      children: [
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(name,
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: colors.textPrimary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(mount,
                                style: TextStyle(
                                    fontSize: 12,
                                    color: colors.textSecondary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text('${total.toStringAsFixed(0)} GB',
                                style: TextStyle(
                                    fontSize: 12, color: colors.textPrimary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text('${avail.toStringAsFixed(0)} GB',
                                style: TextStyle(
                                    fontSize: 12, color: colors.success))),
                        Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Row(
                            children: [
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: usedPercent / 100.0,
                                    backgroundColor: colors.surfaceDark,
                                    color: usedPercent > 85
                                        ? colors.danger
                                        : colors.primary,
                                    minHeight: 6,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text('${usedPercent.toStringAsFixed(0)}%',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: colors.textSecondary)),
                            ],
                          ),
                        ),
                      ],
                    );
                  }),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // 6. Màn hình & Card đồ họa
          if (monitors.isNotEmpty || gpus.isNotEmpty) ...[
            _buildHardwareSectionTitle(
                'Màn hình hiển thị & Card đồ họa (Displays & GPUs)',
                Icons.tv_rounded,
                colors),
            if (monitors.isNotEmpty) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  border: Border.all(color: colors.border),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Table(
                  columnWidths: const {
                    0: FlexColumnWidth(2.0),
                    1: FlexColumnWidth(1.2),
                    2: FlexColumnWidth(1.8),
                    3: FlexColumnWidth(1.0),
                  },
                  children: [
                    TableRow(
                      decoration: BoxDecoration(color: colors.surfaceDark),
                      children: [
                        'Tên màn hình',
                        'Hãng sản xuất',
                        'Số seri',
                        'Năm sản xuất'
                      ]
                          .map((t) => Padding(
                                padding: const EdgeInsets.all(8.0),
                                child: Text(t,
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                        color: colors.textSecondary)),
                              ))
                          .toList(),
                    ),
                    ...monitors.map((m) {
                      final name = m['Name']?.toString() ?? 'Màn hình';
                      final mfg = m['Manufacturer']?.toString() ?? '—';
                      final ser = m['SerialNumber']?.toString() ?? '—';
                      final year = m['Year'] != null && (m['Year'] as num) > 0
                          ? m['Year'].toString()
                          : '—';

                      return TableRow(
                        children: [
                          Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(name,
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: colors.textPrimary))),
                          Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(mfg,
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: colors.textSecondary))),
                          Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(ser,
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontFamily: 'monospace',
                                      color: colors.textPrimary))),
                          Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(year,
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: colors.textSecondary))),
                        ],
                      );
                    }),
                  ],
                ),
              ),
            ],
            if (gpus.isNotEmpty) ...[
              Container(
                decoration: BoxDecoration(
                  border: Border.all(color: colors.border),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Table(
                  columnWidths: const {
                    0: FlexColumnWidth(2.2),
                    1: FlexColumnWidth(2.0),
                    2: FlexColumnWidth(1.0),
                    3: FlexColumnWidth(1.4),
                    4: FlexColumnWidth(1.4),
                  },
                  children: [
                    TableRow(
                      decoration: BoxDecoration(color: colors.surfaceDark),
                      children: [
                        'Card đồ họa (GPU)',
                        'Seri / Mã định danh',
                        'VRAM',
                        'Driver Version',
                        'Độ phân giải'
                      ]
                          .map((t) => Padding(
                                padding: const EdgeInsets.all(8.0),
                                child: Text(t,
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                        color: colors.textSecondary)),
                              ))
                          .toList(),
                    ),
                    ...gpus.map((g) {
                      final name = g['Name']?.toString() ?? 'GPU';
                      final vramMB = g['AdapterRAM_MB'] as num?;
                      final vram = vramMB != null && vramMB > 0
                          ? (vramMB >= 1024
                              ? '${(vramMB / 1024).toStringAsFixed(1)} GB'
                              : '$vramMB MB')
                          : '—';
                      final driver = g['DriverVersion']?.toString() ?? '—';
                      final res = g['Resolution']?.toString() ?? '—';

                      return TableRow(
                        children: [
                          Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(name,
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: colors.textPrimary))),
                          Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: SelectableText(
                              [
                                'S/N: ${g['SerialNumber']?.toString().trim().isNotEmpty == true ? g['SerialNumber'] : 'Không được phần cứng cung cấp'}',
                                if (g['UUID']?.toString().isNotEmpty == true)
                                  'UUID: ${g['UUID']}',
                                if (g['PNPDeviceID']?.toString().isNotEmpty ==
                                    true)
                                  'PnP ID: ${g['PNPDeviceID']}',
                              ].join('\n'),
                              style: TextStyle(
                                  fontSize: 11, color: colors.textSecondary),
                            ),
                          ),
                          Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(vram,
                                  style: TextStyle(
                                      fontSize: 12, color: colors.primary))),
                          Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(driver,
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontFamily: 'monospace',
                                      color: colors.textSecondary))),
                          Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(res.isNotEmpty ? res : '—',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: colors.textSecondary))),
                        ],
                      );
                    }),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
          ],

          // 7. Máy in (Printers)
          if (printers.isNotEmpty) ...[
            _buildHardwareSectionTitle('Máy in đã cài đặt (Printers)',
                Icons.print_rounded, colors),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: colors.border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Table(
                columnWidths: const {
                  0: FlexColumnWidth(2.0),
                  1: FlexColumnWidth(1.4),
                  2: FlexColumnWidth(1.6),
                  3: FlexColumnWidth(0.8),
                  4: FlexColumnWidth(1.0),
                },
                children: [
                  TableRow(
                    decoration: BoxDecoration(color: colors.surfaceDark),
                    children: [
                      'Tên máy in',
                      'Cổng kết nối',
                      'Tên Driver',
                      'Mặc định',
                      'Trạng thái'
                    ]
                        .map((t) => Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(t,
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: colors.textSecondary)),
                            ))
                        .toList(),
                  ),
                  ...printers.map((p) {
                    final name = p['Name']?.toString() ?? 'Máy in';
                    final port = p['PortName']?.toString() ?? '—';
                    final driver = p['DriverName']?.toString() ?? '—';
                    final isDefault = p['Default'] == true;
                    final isOffline = p['WorkOffline'] == true;

                    return TableRow(
                      children: [
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(name,
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: colors.textPrimary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(port,
                                style: TextStyle(
                                    fontSize: 11,
                                    fontFamily: 'monospace',
                                    color: port.startsWith('USB')
                                        ? colors.primary
                                        : colors.textSecondary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(driver,
                                style: TextStyle(
                                    fontSize: 12,
                                    color: colors.textSecondary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(isDefault ? 'Có' : 'Không',
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: isDefault
                                        ? FontWeight.bold
                                        : FontWeight.normal,
                                    color: isDefault
                                        ? colors.success
                                        : colors.textMuted))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(isOffline ? 'Ngoại tuyến' : 'Sẵn sàng',
                                style: TextStyle(
                                    fontSize: 12,
                                    color: isOffline
                                        ? colors.textMuted
                                        : colors.success))),
                      ],
                    );
                  }),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // 8. Thiết bị cắm qua USB (Toàn bộ thiết bị USB)
          if (usbDevices.isNotEmpty) ...[
            _buildHardwareSectionTitle('Thiết bị cắm qua cổng USB (USB Devices)',
                Icons.usb_rounded, colors,
                subtitle: '(${usbDevices.length} thiết bị ghi nhận)'),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: colors.border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Table(
                columnWidths: const {
                  0: FlexColumnWidth(2.0),
                  1: FlexColumnWidth(1.1),
                  2: FlexColumnWidth(1.4),
                  3: FlexColumnWidth(1.8),
                  4: FlexColumnWidth(0.8),
                },
                children: [
                  TableRow(
                    decoration: BoxDecoration(color: colors.surfaceDark),
                    children: [
                      'Tên thiết bị',
                      'Loại (Class)',
                      'Nhà sản xuất',
                      'Số seri / Device ID',
                      'Trạng thái'
                    ]
                        .map((t) => Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(t,
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: colors.textSecondary)),
                            ))
                        .toList(),
                  ),
                  ...usbDevices.map((u) {
                    final name = u['Name']?.toString() ?? 'USB Device';
                    final pClass = u['Class']?.toString() ?? 'USB';
                    final mfg = u['Manufacturer']?.toString() ?? '—';
                    final ser = (u['SerialNumber'] != null &&
                            u['SerialNumber'].toString().isNotEmpty)
                        ? u['SerialNumber'].toString()
                        : (u['DeviceID']?.toString() ?? '—');
                    final status = u['Status']?.toString() ?? 'OK';

                    return TableRow(
                      children: [
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(name,
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: colors.textPrimary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(pClass,
                                style: TextStyle(
                                    fontSize: 12,
                                    color: colors.textSecondary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(mfg,
                                style: TextStyle(
                                    fontSize: 12, color: colors.textMuted))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(ser,
                                style: TextStyle(
                                    fontSize: 11,
                                    fontFamily: 'monospace',
                                    color: colors.textSecondary),
                                overflow: TextOverflow.ellipsis)),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(status,
                                style: TextStyle(
                                    fontSize: 12,
                                    color: status == 'OK'
                                        ? colors.success
                                        : colors.textMuted))),
                      ],
                    );
                  }),
                ],
              ),
            ),
          ] else if (peripherals.isNotEmpty) ...[
            _buildHardwareSectionTitle('Thiết bị ngoại vi (Peripherals)',
                Icons.devices_other_rounded, colors),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: colors.border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Table(
                columnWidths: const {
                  0: FlexColumnWidth(2),
                  1: FlexColumnWidth(1.5),
                  2: FlexColumnWidth(2),
                },
                children: [
                  TableRow(
                    decoration: BoxDecoration(color: colors.surfaceDark),
                    children: ['Tên thiết bị', 'Loại (Class)', 'Nhà sản xuất']
                        .map((t) => Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(t,
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: colors.textSecondary)),
                            ))
                        .toList(),
                  ),
                  ...peripherals.map((p) {
                    final name =
                        p['Name']?.toString() ?? p['name']?.toString() ?? '—';
                    final pClass =
                        p['Class']?.toString() ?? p['class']?.toString() ?? '—';
                    final mfg = p['Manufacturer']?.toString() ??
                        p['manufacturer']?.toString() ??
                        '—';

                    return TableRow(
                      children: [
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(name,
                                style: TextStyle(
                                    fontSize: 12, color: colors.textPrimary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(pClass,
                                style: TextStyle(
                                    fontSize: 12,
                                    color: colors.textSecondary))),
                        Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(mfg,
                                style: TextStyle(
                                    fontSize: 12, color: colors.textMuted))),
                      ],
                    );
                  }),
                ],
              ),
            ),
          ],

          // 9. Thiết bị âm thanh (Sound / Audio Devices)
          if (soundDevices.isNotEmpty) ...[
            _buildHardwareSectionTitle('Thiết bị âm thanh (Audio / Sound)',
                Icons.volume_up_rounded, colors),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: colors.border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Table(
                columnWidths: const {
                  0: FlexColumnWidth(2.5),
                  1: FlexColumnWidth(1.8),
                  2: FlexColumnWidth(1.0),
                },
                children: [
                  TableRow(
                    decoration: BoxDecoration(color: colors.surfaceDark),
                    children: [
                      'Tên thiết bị âm thanh',
                      'Nhà sản xuất',
                      'Trạng thái'
                    ]
                        .map((t) => Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(t,
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: colors.textSecondary)),
                            ))
                        .toList(),
                  ),
                  ...soundDevices.map((s) {
                    final name = s['Name']?.toString() ?? 'Audio Device';
                    final mfg = s['Manufacturer']?.toString() ?? '—';
                    final status = s['Status']?.toString() ?? 'OK';
                    return TableRow(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Text(name,
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: colors.textPrimary)),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Text(mfg,
                              style: TextStyle(
                                  fontSize: 12,
                                  color: colors.textSecondary)),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Text(status,
                              style: TextStyle(
                                  fontSize: 12,
                                  color: status == 'OK'
                                      ? colors.success
                                      : colors.textMuted)),
                        ),
                      ],
                    );
                  }),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // 10. Cổng COM / Serial Ports (Cổng giao tiếp chuyên dụng / Thiết bị y tế / Cân / Máy in)
          if (comPorts.isNotEmpty) ...[
            _buildHardwareSectionTitle(
                'Cổng COM / Serial (Cổng giao tiếp thiết bị y tế, máy in, cân)',
                Icons.settings_input_composite_rounded,
                colors),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: colors.border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Table(
                columnWidths: const {
                  0: FlexColumnWidth(1.2),
                  1: FlexColumnWidth(2.0),
                  2: FlexColumnWidth(2.2),
                },
                children: [
                  TableRow(
                    decoration: BoxDecoration(color: colors.surfaceDark),
                    children: [
                      'Cổng (Port)',
                      'Tên thiết bị',
                      'Mô tả chi tiết'
                    ]
                        .map((t) => Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(t,
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: colors.textSecondary)),
                            ))
                        .toList(),
                  ),
                  ...comPorts.map((c) {
                    final devId = c['DeviceID']?.toString() ?? 'COM';
                    final name = c['Name']?.toString() ?? '—';
                    final desc = c['Description']?.toString() ?? '—';
                    return TableRow(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Text(devId,
                              style: TextStyle(
                                  fontSize: 12,
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.bold,
                                  color: colors.primary)),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Text(name,
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: colors.textPrimary)),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Text(desc,
                              style: TextStyle(
                                  fontSize: 12,
                                  color: colors.textSecondary)),
                        ),
                      ],
                    );
                  }),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // 11. Pin & Nguồn điện (Battery / Power)
          if (battery.isNotEmpty) ...[
            _buildHardwareSectionTitle('Pin & Nguồn điện (Battery / UPS)',
                Icons.battery_charging_full_rounded, colors),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: colors.border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Table(
                columnWidths: const {
                  0: FlexColumnWidth(2.2),
                  1: FlexColumnWidth(1.5),
                  2: FlexColumnWidth(1.5),
                },
                children: [
                  TableRow(
                    decoration: BoxDecoration(color: colors.surfaceDark),
                    children: [
                      'Tên Pin / Bộ nguồn',
                      'Dung lượng còn lại',
                      'Trạng thái nguồn'
                    ]
                        .map((t) => Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(t,
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: colors.textSecondary)),
                            ))
                        .toList(),
                  ),
                  ...battery.map((b) {
                    final name = b['Name']?.toString() ?? 'Battery';
                    final charge = b['EstimatedChargeRemaining'] != null
                        ? '${b['EstimatedChargeRemaining']}%'
                        : '—';
                    final bStatus = b['BatteryStatus'] == 2
                        ? 'Đang dùng nguồn điện (AC)'
                        : (b['BatteryStatus'] == 1
                            ? 'Đang xả pin (Discharging)'
                            : 'Bình thường');
                    return TableRow(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Text(name,
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: colors.textPrimary)),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Text(charge,
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: colors.success)),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Text(bStatus,
                              style: TextStyle(
                                  fontSize: 12,
                                  color: colors.textSecondary)),
                        ),
                      ],
                    );
                  }),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // 12. Phần mềm bảo vệ & Diệt virus (Antivirus)
          if (antivirus.isNotEmpty) ...[
            _buildHardwareSectionTitle(
                'Phần mềm bảo vệ & Diệt virus (Antivirus)',
                Icons.shield_outlined,
                colors),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: colors.border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Table(
                columnWidths: const {
                  0: FlexColumnWidth(2.0),
                  1: FlexColumnWidth(3.0),
                },
                children: [
                  TableRow(
                    decoration: BoxDecoration(color: colors.surfaceDark),
                    children: [
                      'Tên phần mềm diệt virus',
                      'Đường dẫn thực thi'
                    ]
                        .map((t) => Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(t,
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: colors.textSecondary)),
                            ))
                        .toList(),
                  ),
                  ...antivirus.map((a) {
                    final name = a['Name']?.toString() ?? 'Antivirus';
                    final path = a['Path']?.toString() ?? '—';
                    return TableRow(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Row(
                            children: [
                              Icon(Icons.verified_user_rounded,
                                  size: 14, color: colors.success),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(name,
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: colors.textPrimary)),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Text(path,
                              style: TextStyle(
                                  fontSize: 11,
                                  fontFamily: 'monospace',
                                  color: colors.textSecondary)),
                        ),
                      ],
                    );
                  }),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
        ],
      ),
    );
  }

  Widget _buildHardwareSectionTitle(
      String title, IconData icon, AppColorPalette colors,
      {String? subtitle}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8.0, top: 12.0),
      child: Row(
        children: [
          Icon(icon, size: 16, color: colors.primary),
          const SizedBox(width: 8),
          Text(
            title,
            style: TextStyle(
              color: colors.textPrimary,
              fontWeight: FontWeight.bold,
              fontSize: 13,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(width: 8),
            Text(
              subtitle,
              style: TextStyle(
                color: colors.textMuted,
                fontSize: 11,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildNetworkTab(DeviceModel dev, AppColorPalette colors) {
    final ifaces = dev.networkInterfaces;
    final allIps = dev.allIps;

    if (ifaces.isEmpty && allIps.isEmpty) {
      return Center(
        child: Text('Chưa có thông tin mạng nào được gửi từ thiết bị này.',
            style: TextStyle(color: colors.textSecondary)),
      );
    }

    if (ifaces.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Địa chỉ IP ghi nhận:',
                style: TextStyle(
                    fontWeight: FontWeight.bold, color: colors.textPrimary)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: allIps
                  .map((ip) => Chip(
                        label: Text(ip,
                            style: const TextStyle(
                                fontFamily: 'monospace', fontSize: 12)),
                        backgroundColor: colors.surfaceDark,
                        side: BorderSide(color: colors.border),
                      ))
                  .toList(),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: ifaces.length,
      itemBuilder: (ctx, idx) {
        final iface = ifaces[idx];
        final name = iface['name']?.toString() ?? 'Card mạng ${idx + 1}';
        final mac = iface['mac']?.toString() ?? '—';
        final ipsRaw = iface['ips'];
        var ips = (ipsRaw is List)
            ? ipsRaw
                .map((e) => e.toString().trim())
                .where((s) => s.isNotEmpty)
                .toList()
            : <String>[];
        if (ips.isEmpty && dev.ip.isNotEmpty && idx == 0) {
          ips = [dev.ip];
        }

        final gateway = iface['gateway']?.toString() ?? '';
        final subnet = iface['subnet']?.toString() ?? '';
        final dhcp = iface['dhcp']?.toString() ?? '';
        final dnsRaw = iface['dns'];
        final dnsList = (dnsRaw is List)
            ? dnsRaw
                .map((e) => e.toString().trim())
                .where((s) => s.isNotEmpty)
                .toList()
            : <String>[];

        return Card(
          color: colors.surfaceDark,
          margin: const EdgeInsets.only(bottom: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: colors.border),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.settings_ethernet_rounded,
                            size: 18, color: colors.primary),
                        const SizedBox(width: 8),
                        Text(name,
                            style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: colors.textPrimary)),
                      ],
                    ),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: colors.surface,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: colors.border),
                          ),
                          child: Text('MAC: $mac',
                              style: TextStyle(
                                  fontSize: 11,
                                  fontFamily: 'monospace',
                                  color: colors.textSecondary)),
                        ),
                        if (mac.isNotEmpty && mac != '—') ...[
                          IconButton(
                            tooltip: 'Sao chép địa chỉ MAC',
                            icon: Icon(Icons.copy_rounded,
                                size: 14, color: colors.textSecondary),
                            visualDensity: VisualDensity.compact,
                            onPressed: () async {
                              try {
                                await Clipboard.setData(ClipboardData(text: mac));
                                if (!mounted) return;
                                AppToast.info(
                                  context,
                                  title: 'Đã sao chép',
                                  description: 'Đã sao chép địa chỉ MAC',
                                  autoCloseDuration: const Duration(seconds: 2),
                                );
                              } catch (_) {
                                if (!mounted) return;
                                AppToast.error(
                                  context,
                                  title: 'Không thể sao chép',
                                  description: 'Vui lòng thử sao chép địa chỉ MAC lại.',
                                );
                              }
                            },
                          ),
                          const SizedBox(width: 8),
                          Tooltip(
                            message: 'Gửi gói tin WOL đến card mạng này',
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFFF59E0B),
                                side: BorderSide(
                                    color: const Color(0xFFF59E0B)
                                        .withValues(alpha: 0.5)),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                minimumSize: const Size(0, 26),
                                textStyle: const TextStyle(
                                    fontSize: 11, fontWeight: FontWeight.w600),
                              ),
                              icon: const Icon(Icons.power_settings_new_rounded,
                                  size: 13),
                              label: const Text('WOL'),
                              onPressed: () => _sendWol(mac),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text('Địa chỉ IP (IP Addresses):',
                    style: TextStyle(fontSize: 12, color: colors.textMuted)),
                const SizedBox(height: 6),
                if (ips.isEmpty)
                  Text('—',
                      style:
                          TextStyle(fontSize: 12, color: colors.textSecondary))
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: ips.map((ip) {
                      final isIpv6 = ip.contains(':');
                      return Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: isIpv6
                              ? colors.surface
                              : colors.primary.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                              color: isIpv6
                                  ? colors.border
                                  : colors.primary.withValues(alpha: 0.4)),
                        ),
                        child: Text(
                          ip,
                          style: TextStyle(
                            fontSize: 12,
                            fontFamily: 'monospace',
                            color:
                                isIpv6 ? colors.textSecondary : colors.primary,
                            fontWeight:
                                isIpv6 ? FontWeight.normal : FontWeight.w600,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                if (gateway.isNotEmpty ||
                    subnet.isNotEmpty ||
                    dhcp.isNotEmpty ||
                    dnsList.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Divider(
                      color: colors.border.withValues(alpha: 0.5), height: 1),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 16,
                    runSpacing: 8,
                    children: [
                      if (subnet.isNotEmpty)
                        _buildNetworkMetaItem('Subnet Mask', subnet, colors),
                      if (gateway.isNotEmpty)
                        _buildNetworkMetaItem(
                            'Default Gateway', gateway, colors),
                      if (dnsList.isNotEmpty)
                        _buildNetworkMetaItem(
                            'DNS Servers', dnsList.join(', '), colors),
                      if (dhcp.isNotEmpty)
                        _buildNetworkMetaItem('DHCP Server', dhcp, colors),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildNetworkMetaItem(
      String label, String value, AppColorPalette colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: TextStyle(fontSize: 11, color: colors.textMuted)),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 12,
            fontFamily: 'monospace',
            fontWeight: FontWeight.w600,
            color: colors.textPrimary,
          ),
        ),
      ],
    );
  }

  static String _formatCpuSerial(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return 'Không được phần cứng cung cấp';
    }
    final trimmed = raw.trim();
    final lower = trimmed.toLowerCase();
    if (lower.contains('to be filled') ||
        lower == 'none' ||
        lower == 'n/a' ||
        lower == 'default string' ||
        lower == 'unknown' ||
        RegExp(r'^0+$').hasMatch(trimmed)) {
      return '$trimmed (Chưa nạp trong BIOS)';
    }
    return trimmed;
  }

  static String _formatRamSerial(String? raw) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '—') return '—';
    final trimmed = raw.trim();
    final lower = trimmed.toLowerCase();
    if (RegExp(r'^0+$').hasMatch(trimmed) ||
        lower.contains('to be filled') ||
        lower == 'none' ||
        lower == 'unknown' ||
        lower == 'n/a') {
      return '$trimmed (Chưa nạp trong SPD)';
    }
    if (RegExp(r'^[0-9A-Fa-f]{8}$').hasMatch(trimmed)) {
      try {
        final decVal = int.parse(trimmed, radix: 16);
        return '$trimmed (Dec: $decVal)';
      } catch (_) {
        return trimmed;
      }
    }
    return trimmed;
  }

  Widget _buildInfoRow(String label, String value, AppColorPalette colors,
      {bool copyable = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 180,
            child: Text(label,
                style: TextStyle(color: colors.textMuted, fontSize: 13)),
          ),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    value,
                    style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w500),
                  ),
                ),
                if (copyable)
                  IconButton(
                    icon: Icon(Icons.copy_rounded,
                        size: 14, color: colors.textSecondary),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: value));
                      AppToast.info(
                        context,
                        title: 'Đã sao chép',
                        description: 'Đã sao chép $label',
                        autoCloseDuration: const Duration(seconds: 2),
                      );
                    },
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVipTab(DeviceModel dev, AppColorPalette colors) {
    return VipAccessSection(
      device: dev,
      isCurrentUserSuperAdmin: _isCurrentUserSuperAdmin,
      onSaved: () => context.read<DeviceBloc>().add(DeviceFetchRequested()),
    );
  }
}

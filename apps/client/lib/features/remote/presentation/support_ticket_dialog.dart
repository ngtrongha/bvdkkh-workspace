import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../auth/providers/auth_providers.dart';
import '../providers/support_ticket_provider.dart';
import 'remote_stitch_colors.dart';

Future<void> showSupportTicketDialog(BuildContext context, WidgetRef ref) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const SupportTicketDialog(),
  );
}

enum _SupportCategory {
  hisLis('his_lis', 'Phần mềm Bệnh viện (HIS / LIS / PACS)'),
  printer('printer', 'Lỗi Máy In / Không in được phiếu'),
  network('network', 'Mất mạng / Không kết nối được Internet'),
  slowPc('slow_pc', 'Máy tính bị chậm / Treo máy'),
  softwareInstall('software_install', 'Cần cài đặt phần mềm mới'),
  hardwareOther('hardware_other', 'Sự cố phần cứng / Khác');

  const _SupportCategory(this.key, this.label);
  final String key;
  final String label;
}

class SupportTicketDialog extends HookConsumerWidget {
  const SupportTicketDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final ticketState = ref.watch(supportTicketProvider);
    final isDark = RemoteStitchColors.isDark(context);
    final primaryText = RemoteStitchColors.textPrimaryOf(context);
    final secondaryText = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF64748B);
    final cardBg = isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFCBD5E1);
    final inputBg = isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC);

    final resolvedCode = useMemoized(
      () => ref.read(supportTicketProvider.notifier).resolveLocalDeviceCode(),
    );
    final deviceCtrl = useTextEditingController(text: resolvedCode);
    final descCtrl = useTextEditingController();
    final contactNameCtrl = useTextEditingController(
      text: auth.user != null
          ? '${auth.user!.fullName} (${auth.user!.employeeCode})'
          : (Platform.environment['USERNAME'] ??
                Platform.environment['USER'] ??
                ''),
    );
    final phoneCtrl = useTextEditingController();
    final selectedCategory = useState(_SupportCategory.hisLis);
    final selectedPriority = useState('normal');
    final includeLogs = useState(true);
    final attachedFiles = useState<List<File>>(const []);
    final localError = useState<String?>(null);
    final ipAddress = useState('');
    final hostname = useMemoized(() => Platform.localHostname);
    final accountLabel = auth.user != null
        ? '${auth.user!.fullName} (${auth.user!.employeeCode})'
        : (Platform.environment['USERNAME'] ??
              Platform.environment['USER'] ??
              '');

    useEffect(() {
      var cancelled = false;
      () async {
        try {
          final interfaces = await NetworkInterface.list(
            type: InternetAddressType.IPv4,
            includeLoopback: false,
          );
          for (final iface in interfaces) {
            final name = iface.name.toLowerCase();
            if (name.contains('vethernet') ||
                name.contains('virtual') ||
                name.contains('wsl') ||
                name.contains('vmware')) {
              continue;
            }
            for (final addr in iface.addresses) {
              if (!addr.isLoopback && !addr.address.startsWith('169.254.')) {
                if (!cancelled) ipAddress.value = addr.address;
                return;
              }
            }
          }
        } catch (_) {}
      }();
      return () {
        cancelled = true;
      };
    }, const []);

    Future<void> pickAttachments() async {
      if (attachedFiles.value.length >= 5) {
        localError.value = 'Chỉ đính kèm tối đa 5 tệp tin.';
        return;
      }
      try {
        final picked = await openFiles();
        if (picked.isEmpty) return;
        final next = List<File>.from(attachedFiles.value);
        String? warning;
        for (final xf in picked) {
          if (next.length >= 5) break;
          final f = File(xf.path);
          if (!f.existsSync()) continue;
          if (f.lengthSync() > 10 * 1024 * 1024) {
            warning = 'Một tệp vượt quá 10MB đã được bỏ qua.';
            continue;
          }
          if (!next.any((e) => e.path == f.path)) {
            next.add(f);
          }
        }
        attachedFiles.value = next;
        localError.value = warning;
      } catch (_) {}
    }

    Future<void> handleSubmit() async {
      final desc = descCtrl.text.trim();
      if (desc.length < 5) {
        localError.value =
            'Vui lòng nhập mô tả sự cố cụ thể hơn (tối thiểu 5 ký tự).';
        return;
      }
      localError.value = null;
      final ok = await ref
          .read(supportTicketProvider.notifier)
          .submitTicket(
            deviceCode: deviceCtrl.text,
            category: selectedCategory.value.key,
            priority: selectedPriority.value,
            description: desc,
            contactPhone: phoneCtrl.text,
          );
      if (ok && context.mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Đã gửi yêu cầu hỗ trợ tới CNTT.')),
        );
      }
    }

    InputDecoration inputDeco(String hint, Widget? prefixIcon) {
      return InputDecoration(
        prefixIcon: prefixIcon,
        hintText: hint.isEmpty ? null : hint,
        hintStyle: const TextStyle(fontSize: 12),
        filled: true,
        fillColor: inputBg,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: borderColor),
        ),
        focusedBorder: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(6)),
          borderSide: BorderSide(
            color: RemoteStitchColors.roseRed,
            width: 1.5,
          ),
        ),
      );
    }

    final displayError = localError.value ?? ticketState.error;

    return Dialog(
      backgroundColor: RemoteStitchColors.surfaceOf(context),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Rose Red Header matching original bvdkkh-remote support_dialog.dart
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              color: RemoteStitchColors.roseRed,
              child: Row(
                children: [
                  const Icon(
                    Icons.support_agent_rounded,
                    color: Colors.white,
                    size: 24,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'BÁO SỰ CỐ KỸ THUẬT IT',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                            letterSpacing: 0.5,
                          ),
                        ),
                        Text(
                          'BVĐK Tỉnh Khánh Hòa - Hỗ trợ kỹ thuật từ xa',
                          style: TextStyle(color: Colors.white70, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.close,
                      color: Colors.white,
                      size: 20,
                    ),
                    onPressed: ticketState.submitting
                        ? null
                        : () => Navigator.of(context).pop(),
                    tooltip: 'Đóng',
                  ),
                ],
              ),
            ),

            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // System Info Strip
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: borderColor),
                      ),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _InfoBadge(
                            label: 'ID Máy',
                            value: deviceCtrl.text,
                            icon: Icons.computer,
                            primaryText: primaryText,
                            secondaryText: secondaryText,
                          ),
                          _InfoBadge(
                            label: 'Máy tính',
                            value: hostname,
                            icon: Icons.desktop_mac,
                            primaryText: primaryText,
                            secondaryText: secondaryText,
                          ),
                          if (accountLabel.isNotEmpty)
                            _InfoBadge(
                              label: 'Tài khoản',
                              value: accountLabel,
                              icon: Icons.person,
                              primaryText: primaryText,
                              secondaryText: secondaryText,
                            ),
                          if (ipAddress.value.isNotEmpty)
                            _InfoBadge(
                              label: 'IP',
                              value: ipAddress.value,
                              icon: Icons.network_check,
                              primaryText: primaryText,
                              secondaryText: secondaryText,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Editable Device Code (compact inline)
                    Row(
                      children: [
                        Text(
                          'Mã máy trạm:',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                            color: primaryText,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            key: const Key('f8_device_code'),
                            controller: deviceCtrl,
                            style: TextStyle(
                              color: primaryText,
                              fontSize: 13,
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w600,
                            ),
                            decoration: inputDeco(
                              'Mã thiết bị 9 số',
                              Icon(
                                Icons.dialpad_outlined,
                                size: 16,
                                color: secondaryText,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Category & Priority Row
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Danh mục sự cố *',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  color: primaryText,
                                ),
                              ),
                              const SizedBox(height: 6),
                              DropdownButtonFormField<_SupportCategory>(
                                initialValue: selectedCategory.value,
                                isExpanded: true,
                                dropdownColor: cardBg,
                                style: TextStyle(
                                  color: primaryText,
                                  fontSize: 13,
                                ),
                                decoration: inputDeco('', null),
                                items: _SupportCategory.values
                                    .map(
                                      (c) => DropdownMenuItem(
                                        value: c,
                                        child: Text(
                                          c.label,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) {
                                  if (val != null) {
                                    selectedCategory.value = val;
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Mức độ ưu tiên',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  color: primaryText,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  Expanded(
                                    child: _PriorityButton(
                                      label: 'Bình thường',
                                      selected:
                                          selectedPriority.value == 'normal',
                                      color: const Color(0xFF2563EB),
                                      unselectedBg: cardBg,
                                      unselectedBorder: borderColor,
                                      unselectedText: secondaryText,
                                      onTap: () =>
                                          selectedPriority.value = 'normal',
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: _PriorityButton(
                                      label: 'Khẩn cấp',
                                      selected:
                                          selectedPriority.value == 'urgent',
                                      color: RemoteStitchColors.emergencyRed,
                                      unselectedBg: cardBg,
                                      unselectedBorder: borderColor,
                                      unselectedText: secondaryText,
                                      onTap: () =>
                                          selectedPriority.value = 'urgent',
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Description
                    Text(
                      'Mô tả chi tiết sự cố *',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                        color: primaryText,
                      ),
                    ),
                    const SizedBox(height: 4),
                    TextField(
                      key: const Key('f8_description'),
                      controller: descCtrl,
                      maxLines: 3,
                      style: TextStyle(color: primaryText, fontSize: 13),
                      decoration: inputDeco(
                        'Mô tả cụ thể sự cố đang gặp phải (ví dụ: máy in phòng khám không in được phiếu chỉ định, không kết nối được mạng HIS...)',
                        null,
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Contact Name & Phone
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Họ tên người gửi',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  color: primaryText,
                                ),
                              ),
                              const SizedBox(height: 6),
                              TextField(
                                controller: contactNameCtrl,
                                style: TextStyle(
                                  color: primaryText,
                                  fontSize: 13,
                                ),
                                decoration: inputDeco(
                                  'Tên bác sĩ / điều dưỡng...',
                                  Icon(
                                    Icons.person_outline,
                                    size: 18,
                                    color: secondaryText,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Số điện thoại / Máy lẻ',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  color: primaryText,
                                ),
                              ),
                              const SizedBox(height: 6),
                              TextField(
                                controller: phoneCtrl,
                                keyboardType: TextInputType.phone,
                                style: TextStyle(
                                  color: primaryText,
                                  fontSize: 13,
                                ),
                                decoration: inputDeco(
                                  'Ví dụ: 102, 0905...',
                                  Icon(
                                    Icons.phone_outlined,
                                    size: 18,
                                    color: secondaryText,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Attachments & Logs
                    Wrap(
                      spacing: 12,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: isDark
                                ? const Color(0xFF60A5FA)
                                : const Color(0xFF2563EB),
                            side: BorderSide(
                              color: isDark
                                  ? const Color(0xFF3B82F6)
                                  : const Color(0xFF93C5FD),
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(Icons.attach_file, size: 16),
                          label: Text(
                            attachedFiles.value.isEmpty
                                ? 'Đính kèm ảnh / tệp tin'
                                : 'Đã đính kèm (${attachedFiles.value.length}/5)',
                            style: const TextStyle(fontSize: 12),
                          ),
                          onPressed: pickAttachments,
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Checkbox(
                              value: includeLogs.value,
                              activeColor: RemoteStitchColors.roseRed,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              onChanged: (v) => includeLogs.value = v ?? true,
                            ),
                            Text(
                              'Gửi kèm log BVDKKH Workspace',
                              style: TextStyle(
                                fontSize: 12,
                                color: secondaryText,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),

                    if (attachedFiles.value.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: attachedFiles.value.map((f) {
                          final fileName = f.path
                              .split(Platform.pathSeparator)
                              .last;
                          return Chip(
                            label: Text(
                              fileName,
                              style: TextStyle(
                                fontSize: 11,
                                color: primaryText,
                              ),
                            ),
                            deleteIcon: Icon(
                              Icons.close,
                              size: 14,
                              color: secondaryText,
                            ),
                            onDeleted: () => attachedFiles.value = attachedFiles
                                .value
                                .where((e) => e.path != f.path)
                                .toList(),
                            visualDensity: VisualDensity.compact,
                          );
                        }).toList(),
                      ),
                    ],

                    if (displayError != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF450A0A)
                              : Colors.red.shade50,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: isDark
                                ? RemoteStitchColors.emergencyRed
                                : Colors.red.shade200,
                          ),
                        ),
                        child: Text(
                          displayError,
                          style: TextStyle(
                            color: isDark
                                ? const Color(0xFFFCA5A5)
                                : Colors.red.shade800,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),

                    // Bottom Actions
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: secondaryText,
                            side: BorderSide(color: borderColor),
                          ),
                          onPressed: ticketState.submitting
                              ? null
                              : () => Navigator.of(context).pop(),
                          child: const Text('HỦY BỎ'),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          key: const Key('f8_submit'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: RemoteStitchColors.roseRed,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                          icon: ticketState.submitting
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.send_rounded, size: 16),
                          label: const Text(
                            'GỬI YÊU CẦU HỖ TRỢ',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                          onPressed: ticketState.submitting
                              ? null
                              : handleSubmit,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoBadge extends StatelessWidget {
  const _InfoBadge({
    required this.label,
    required this.value,
    required this.icon,
    required this.primaryText,
    required this.secondaryText,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color primaryText;
  final Color secondaryText;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: secondaryText),
        const SizedBox(width: 4),
        Text('$label: ', style: TextStyle(color: secondaryText, fontSize: 11)),
        Text(
          value.isNotEmpty ? value : 'N/A',
          style: TextStyle(
            color: primaryText,
            fontWeight: FontWeight.bold,
            fontSize: 11,
            fontFamily: 'monospace',
          ),
        ),
      ],
    );
  }
}

class _PriorityButton extends StatelessWidget {
  const _PriorityButton({
    required this.label,
    required this.selected,
    required this.color,
    required this.unselectedBg,
    required this.unselectedBorder,
    required this.unselectedText,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color color;
  final Color unselectedBg;
  final Color unselectedBorder;
  final Color unselectedText;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? color : unselectedBg,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected ? color : unselectedBorder,
            width: selected ? 1.5 : 1,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: selected ? Colors.white : unselectedText,
            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
            fontSize: 12,
          ),
        ),
      ),
    );
  }
}

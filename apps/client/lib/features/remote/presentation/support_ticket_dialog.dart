import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../auth/providers/auth_providers.dart';
import '../providers/support_ticket_provider.dart';

Future<void> showSupportTicketDialog(BuildContext context, WidgetRef ref) {
  return showDialog<void>(
    context: context,
    builder: (_) => const SupportTicketDialog(),
  );
}

class SupportTicketDialog extends HookConsumerWidget {
  const SupportTicketDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final ticketState = ref.watch(supportTicketProvider);
    final p = context.palette;

    final deviceCode = useMemoized(
      () => ref.read(supportTicketProvider.notifier).resolveLocalDeviceCode(),
    );
    final deviceCtrl = useTextEditingController(text: deviceCode);
    final phoneCtrl = useTextEditingController();
    final descCtrl = useTextEditingController();
    final category = useState('general');
    final priority = useState('normal');

    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.support_agent_rounded, color: AppTheme.primaryBlue),
          SizedBox(width: 8),
          Text('Báo sự cố CNTT (F8)'),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (auth.user != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: p.surfaceSubtle,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.border),
                  ),
                  child: Text(
                    'Người báo: ${auth.user!.fullName} (${auth.user!.employeeCode})',
                    style: TextStyle(fontSize: 13, color: p.inkPrimary),
                  ),
                ),
              TextField(
                key: const Key('f8_device_code'),
                controller: deviceCtrl,
                decoration: const InputDecoration(
                  labelText: 'Mã máy trạm',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: category.value,
                      decoration: const InputDecoration(
                        labelText: 'Phân loại',
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'general',
                          child: Text('Phần mềm chung'),
                        ),
                        DropdownMenuItem(value: 'his', child: Text('HIS / LIS')),
                        DropdownMenuItem(
                          value: 'printer',
                          child: Text('Máy in / Scan'),
                        ),
                        DropdownMenuItem(
                          value: 'network',
                          child: Text('Mạng nội bộ'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) category.value = v;
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: priority.value,
                      decoration: const InputDecoration(
                        labelText: 'Mức ưu tiên',
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'normal',
                          child: Text('Bình thường'),
                        ),
                        DropdownMenuItem(value: 'urgent', child: Text('Khẩn')),
                      ],
                      onChanged: (v) {
                        if (v != null) priority.value = v;
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phoneCtrl,
                decoration: const InputDecoration(
                  labelText: 'Số điện thoại / Số nội bộ',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('f8_description'),
                controller: descCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Mô tả sự cố *',
                  hintText: 'Ví dụ: Không in được phiếu xét nghiệm phòng 204',
                ),
              ),
              if (ticketState.error != null) ...[
                const SizedBox(height: 8),
                Text(
                  ticketState.error!,
                  style: TextStyle(color: p.crimsonInk, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: ticketState.submitting
              ? null
              : () => Navigator.of(context).pop(),
          child: const Text('Đóng'),
        ),
        FilledButton.icon(
          key: const Key('f8_submit'),
          onPressed: ticketState.submitting
              ? null
              : () async {
                  final ok = await ref
                      .read(supportTicketProvider.notifier)
                      .submitTicket(
                        deviceCode: deviceCtrl.text,
                        category: category.value,
                        priority: priority.value,
                        description: descCtrl.text,
                        contactPhone: phoneCtrl.text,
                      );
                  if (ok && context.mounted) {
                    Navigator.of(context).pop();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Đã gửi yêu cầu hỗ trợ tới CNTT.'),
                      ),
                    );
                  }
                },
          icon: ticketState.submitting
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.send_rounded, size: 16),
          label: const Text('Gửi yêu cầu'),
        ),
      ],
    );
  }
}

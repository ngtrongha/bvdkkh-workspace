import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_toast.dart';
import '../../data/models/org_rbac_models.dart';
import '../../data/models/user_model.dart';
import '../../data/repositories/user_repository.dart';

Future<void> showActivationCodeResultDialog(
  BuildContext context, {
  required String employeeCode,
  required String activationCode,
  String expiresAt = '',
}) {
  final colors = AppColors.of(context);
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: colors.success.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(Icons.vpn_key_rounded, color: colors.success, size: 20),
          ),
          const SizedBox(width: 12),
          Text(
            'Mã kích hoạt lần đầu',
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 17,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Mã nhân viên: $employeeCode',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              decoration: BoxDecoration(
                color: colors.surfaceDark,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: colors.success.withValues(alpha: 0.45),
                ),
              ),
              child: SelectableText(
                activationCode,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 3,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              expiresAt.isNotEmpty
                  ? 'Mã dùng một lần, hết hạn lúc: $expiresAt'
                  : 'Mã chỉ dùng một lần và hết hạn sau 24 giờ.',
              style: TextStyle(color: colors.textSecondary, fontSize: 12),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Đóng'),
        ),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: colors.primary,
            foregroundColor: colors.primaryButtonText,
          ),
          icon: const Icon(Icons.copy_rounded, size: 16),
          label: const Text('Sao chép & đóng'),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: activationCode));
            Navigator.of(ctx).pop();
            AppToast.success(
              context,
              title: 'Đã sao chép',
              description: 'Đã sao chép mã kích hoạt của $employeeCode',
            );
          },
        ),
      ],
    ),
  );
}

Future<void> showStorageQuotaDialog(
  BuildContext context, {
  required UserModel user,
  required UserRepository repository,
  required VoidCallback onUpdated,
}) {
  const presetsMb = <int>[100, 250, 500, 1024, 2048, 5120];
  final currentMb = (user.storageQuotaBytes / (1024 * 1024)).round();
  final controller = TextEditingController(text: '$currentMb');
  final colors = AppColors.of(context);
  var saving = false;
  String? errorText;

  return showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final parsedMb = int.tryParse(controller.text.trim()) ?? -1;
        final belowUsed =
            parsedMb >= 0 && parsedMb * 1024 * 1024 < user.storageUsedBytes;

        return AlertDialog(
          backgroundColor: colors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            'Hạn mức lưu trữ My Document (${user.username})',
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 17,
              fontWeight: FontWeight.bold,
            ),
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  user.displayName,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Đang dùng: ${user.storageDisplay}',
                  style: TextStyle(color: colors.textSecondary, fontSize: 12),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final mb in presetsMb)
                      ChoiceChip(
                        label: Text(mb >= 1024 ? '${mb ~/ 1024} GB' : '$mb MB'),
                        selected: parsedMb == mb,
                        onSelected: (_) {
                          setState(() {
                            controller.text = '$mb';
                            errorText = null;
                          });
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: controller,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (_) => setState(() => errorText = null),
                  style: TextStyle(color: colors.textPrimary),
                  decoration: InputDecoration(
                    labelText: 'Hạn mức tùy chỉnh (MB)',
                    helperText: 'Mặc định 100 MB, tối đa 102400 MB (100 GB)',
                    errorText: errorText,
                  ),
                ),
                if (belowUsed) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Lưu ý: Hạn mức thấp hơn dung lượng đang dùng. Người dùng sẽ không tải thêm được tệp mới.',
                    style: TextStyle(color: colors.warning, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: saving ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Hủy'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: colors.primary,
                foregroundColor: colors.primaryButtonText,
              ),
              onPressed: saving
                  ? null
                  : () async {
                      final mb = int.tryParse(controller.text.trim());
                      if (mb == null || mb < 0 || mb > 102400) {
                        setState(() => errorText =
                            'Vui lòng nhập giá trị từ 0 đến 102400 MB.');
                        return;
                      }
                      setState(() => saving = true);
                      try {
                        await repository.updateStorageQuota(
                          user.uuid,
                          mb * 1024 * 1024,
                        );
                        if (!ctx.mounted) return;
                        Navigator.of(ctx).pop();
                        AppToast.success(
                          context,
                          title: 'Đã cập nhật hạn mức',
                          description:
                              '${user.username}: ${formatStorageBytes(mb * 1024 * 1024)}',
                        );
                        onUpdated();
                      } catch (e) {
                        if (ctx.mounted) {
                          setState(() {
                            saving = false;
                            errorText = e.toString().replaceAll('Exception: ', '');
                          });
                        }
                      }
                    },
              child: Text(saving ? 'Đang lưu...' : 'Lưu hạn mức'),
            ),
          ],
        );
      },
    ),
  );
}

Future<void> showBulkImportUsersDialog(
  BuildContext context, {
  required List<DepartmentModel> departments,
  required List<PositionModel> positions,
  required UserRepository repository,
  required VoidCallback onImported,
}) {
  final csvController = TextEditingController();
  final colors = AppColors.of(context);
  var importing = false;
  BulkImportResult? result;
  String? errorText;

  return showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        return AlertDialog(
          backgroundColor: colors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            'Nhập danh sách nhân viên (CSV)',
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 17,
              fontWeight: FontWeight.bold,
            ),
          ),
          content: SizedBox(
            width: 580,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Định dạng mỗi dòng: employee_code,full_name,title,department_code,role\n'
                    'Ví dụ: BS010,Nguyễn Văn An,Bác sĩ điều trị,ICU,doctor',
                    style: TextStyle(color: colors.textSecondary, fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: csvController,
                    maxLines: 8,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                    decoration: InputDecoration(
                      hintText:
                          'BS010,Nguyễn Văn An,Bác sĩ điều trị,ICU,doctor\nDD020,Trần Thị Bình,Điều dưỡng,CAP_CUU,nurse',
                      errorText: errorText,
                      alignLabelWithHint: true,
                    ),
                  ),
                  if (result != null) ...[
                    const SizedBox(height: 14),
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
                          Text(
                            'Thành công: ${result!.provisioned.length} · Lỗi: ${result!.errors.length}',
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                          if (result!.provisioned.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            SelectableText(
                              result!.provisioned
                                  .map((p) =>
                                      '${p.employeeCode}: ${p.activationCode}')
                                  .join('\n'),
                              style: TextStyle(
                                color: colors.success,
                                fontFamily: 'monospace',
                                fontSize: 12,
                              ),
                            ),
                          ],
                          if (result!.errors.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              result!.errors
                                  .map((e) =>
                                      '${e['employee_code']}: ${e['reason']}')
                                  .join('\n'),
                              style: const TextStyle(
                                color: AppColors.danger,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            if (result != null && result!.provisioned.isNotEmpty)
              OutlinedButton.icon(
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('Sao chép mã'),
                onPressed: () {
                  final text = result!.provisioned
                      .map((p) => '${p.employeeCode},${p.activationCode}')
                      .join('\n');
                  Clipboard.setData(ClipboardData(text: text));
                  AppToast.success(
                    context,
                    title: 'Đã sao chép',
                    description: 'Đã sao chép danh sách mã kích hoạt',
                  );
                },
              ),
            OutlinedButton(
              onPressed: importing ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Đóng'),
            ),
            if (result == null)
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: colors.primary,
                  foregroundColor: colors.primaryButtonText,
                ),
                icon: const Icon(Icons.upload_file_rounded, size: 16),
                label: Text(importing ? 'Đang nhập...' : 'Nhập danh sách'),
                onPressed: importing
                    ? null
                    : () async {
                        final lines = csvController.text
                            .split(RegExp(r'\r?\n'))
                            .map((l) => l.trim())
                            .where((l) => l.isNotEmpty)
                            .toList();
                        if (lines.isEmpty) {
                          setState(() => errorText =
                              'Vui lòng dán ít nhất 1 dòng dữ liệu CSV.');
                          return;
                        }
                        if (departments.isEmpty) {
                          setState(() => errorText =
                              'Chưa có danh sách Khoa/Phòng. Hãy tạo đơn vị trước.');
                          return;
                        }

                        final deptByCode = {
                          for (final d in departments)
                            d.code.trim().toUpperCase(): d.id,
                        };
                        final deptByName = {
                          for (final d in departments)
                            d.name.trim().toLowerCase(): d.id,
                        };
                        final defaultDeptId = departments.first.id;
                        final payload = <Map<String, dynamic>>[];

                        for (final line in lines) {
                          if (line.toLowerCase().startsWith('employee_code,')) {
                            continue;
                          }
                          final parts =
                              line.split(',').map((p) => p.trim()).toList();
                          if (parts.length < 2 ||
                              parts[0].isEmpty ||
                              parts[1].isEmpty) {
                            setState(() => errorText =
                                'Dòng không hợp lệ: "$line" (cần ít nhất mã NV, họ tên)');
                            return;
                          }
                          final deptKey =
                              parts.length > 3 ? parts[3] : '';
                          final deptId = deptByCode[deptKey.toUpperCase()] ??
                              deptByName[deptKey.toLowerCase()] ??
                              defaultDeptId;
                          final roleStr =
                              parts.length > 4 && parts[4].isNotEmpty
                                  ? parts[4].toLowerCase()
                                  : 'staff';
                          final posId = positions
                              .where((p) =>
                                  p.code.toLowerCase() == roleStr ||
                                  (roleStr == 'doctor' && p.code == 'DOCTOR') ||
                                  (roleStr == 'nurse' && p.code == 'NURSE'))
                              .firstOrNull
                              ?.id;
                          payload.add({
                            'employee_code': parts[0].toUpperCase(),
                            'full_name': parts[1],
                            'title': parts.length > 2 ? parts[2] : '',
                            'department_id': deptId,
                            'role': roleStr,
                            if (posId != null) 'position_id': posId,
                          });
                        }

                        setState(() {
                          importing = true;
                          errorText = null;
                        });
                        try {
                          final res = await repository.bulkImportUsers(payload);
                          if (!ctx.mounted) return;
                          setState(() {
                            importing = false;
                            result = res;
                          });
                          onImported();
                        } catch (e) {
                          if (ctx.mounted) {
                            setState(() {
                              importing = false;
                              errorText =
                                  e.toString().replaceAll('Exception: ', '');
                            });
                          }
                        }
                      },
              ),
          ],
        );
      },
    ),
  );
}

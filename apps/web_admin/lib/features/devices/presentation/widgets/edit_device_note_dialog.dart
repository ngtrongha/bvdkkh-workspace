import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_toast.dart';
import '../../data/models/device_model.dart';
import '../bloc/device_bloc.dart';

class EditDeviceNoteDialog extends StatefulWidget {
  final DeviceModel device;

  const EditDeviceNoteDialog({
    super.key,
    required this.device,
  });

  static Future<void> show(BuildContext context, DeviceModel device) {
    return showDialog(
      context: context,
      builder: (ctx) => EditDeviceNoteDialog(device: device),
    );
  }

  @override
  State<EditDeviceNoteDialog> createState() => _EditDeviceNoteDialogState();
}

class _EditDeviceNoteDialogState extends State<EditDeviceNoteDialog> {
  late final TextEditingController _noteController;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _noteController = TextEditingController(text: widget.device.note);
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  void _saveNote() {
    final note = _noteController.text.trim();
    setState(() => _isSaving = true);
    context.read<DeviceBloc>().add(DeviceNoteUpdated(
          deviceCode: widget.device.deviceCode,
          note: note,
        ));
    Navigator.of(context).pop();
    AppToast.success(
      context,
      title: 'Đã cập nhật',
      description: 'Đã cập nhật ghi chú thiết bị',
    );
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
        width: context.isCompact ? double.infinity : 480,
        padding:
            context.isCompact ? const EdgeInsets.all(16) : const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.edit_note_rounded,
                      color: colors.primary, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Ghi chú thiết bị',
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        dev.hostname.isNotEmpty
                            ? '${dev.hostname} (${dev.deviceCode})'
                            : dev.deviceCode,
                        style: TextStyle(color: colors.textMuted, fontSize: 12),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded,
                      color: colors.textSecondary, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Note Text Field
            Text(
              'Nội dung ghi chú / Phòng ban / Vị trí máy:',
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _noteController,
              autofocus: true,
              maxLines: 4,
              minLines: 3,
              style: TextStyle(color: colors.textPrimary, fontSize: 13),
              decoration: InputDecoration(
                hintText:
                    'Ví dụ: Phòng Kế toán - Tầng 2, Máy in viện phí, Bác sĩ Nguyễn Văn A...',
                hintStyle: TextStyle(color: colors.textMuted, fontSize: 13),
                filled: true,
                fillColor: colors.surfaceDark,
                contentPadding: const EdgeInsets.all(12),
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
                  borderSide: BorderSide(color: colors.primary, width: 1.5),
                ),
              ),
            ),
            const SizedBox(height: 20),

            // Action Buttons
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.textSecondary,
                    side: BorderSide(color: colors.border),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Hủy'),
                ),
                const SizedBox(width: 10),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colors.primary,
                    foregroundColor: colors.primaryButtonText,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 18, vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  icon: _isSaving
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.check_rounded, size: 16),
                  label: const Text('Lưu ghi chú',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  onPressed: _isSaving ? null : _saveNote,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

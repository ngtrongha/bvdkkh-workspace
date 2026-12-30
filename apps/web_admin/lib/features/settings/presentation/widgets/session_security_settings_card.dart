import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/network/dio_client.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';

class SessionSecuritySettingsCard extends StatefulWidget {
  const SessionSecuritySettingsCard({super.key});

  @override
  State<SessionSecuritySettingsCard> createState() => _SessionSecuritySettingsCardState();
}

class _SessionSecuritySettingsCardState extends State<SessionSecuritySettingsCard> {
  bool _isLoading = true;
  bool _isSaving = false;

  int _selectedHours = 12;
  final TextEditingController _customHoursController = TextEditingController(text: '12');

  final List<int> _presetHours = [4, 8, 12, 24, 72, 168];

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    _customHoursController.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    setState(() => _isLoading = true);
    try {
      final client = getIt<DioClient>();
      final resp = await client.dio.get('/admin/settings/security');
      final data = resp.data as Map<String, dynamic>;
      final inner = (data['data'] as Map<String, dynamic>?) ?? data;

      final hours = int.tryParse(inner['session_duration_hours']?.toString() ?? '12') ?? 12;
      _selectedHours = hours;
      _customHoursController.text = hours.toString();
    } catch (_) {
      // Default to 12h if not configured yet
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _saveSettings() async {
    final hours = int.tryParse(_customHoursController.text.trim()) ?? _selectedHours;
    if (hours < 1 || hours > 720) {
      AppToast.error(
        context,
        title: 'Thời lượng không hợp lệ',
        description: 'Vui lòng nhập thời lượng phiên từ 1 đến 720 giờ (tối đa 30 ngày).',
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final client = getIt<DioClient>();
      final resp = await client.dio.post('/admin/settings/security', data: {
        'session_duration_hours': hours,
      });
      final resData = resp.data as Map<String, dynamic>;

      if (mounted) {
        setState(() => _selectedHours = hours);
        AppToast.success(
          context,
          title: 'Cập nhật thành công',
          description: resData['message'] ?? 'Đã lưu thời lượng phiên đăng nhập $hours giờ.',
        );
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(
          context,
          title: 'Lỗi cập nhật',
          description: 'Không thể lưu cài đặt bảo mật: $e',
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  String _formatHoursLabel(int h) {
    if (h == 4) return '4 Giờ';
    if (h == 8) return '8 Giờ (Ca chuẩn)';
    if (h == 12) return '12 Giờ (Khuyến nghị)';
    if (h == 24) return '24 Giờ (1 Ngày)';
    if (h == 72) return '72 Giờ (3 Ngày)';
    if (h == 168) return '7 Ngày (1 Tuần)';
    return '$h Giờ';
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    if (_isLoading) {
      return Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
          border: Border.all(color: colors.border),
        ),
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    return Container(
      padding: const EdgeInsets.all(20),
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
              Icon(Icons.timer_outlined, color: colors.textSecondary, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Thời lượng Phiên Đăng nhập & Bảo mật (Session Timeout)',
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Quy định thời gian hiệu lực của Token đăng nhập và cơ chế gia hạn phiên trượt',
                      style: TextStyle(color: colors.textSecondary, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Divider(color: colors.border, height: 24),

          // Sliding session info banner
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.surfaceDark,
              borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
              border: Border.all(color: colors.border),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.autorenew_rounded, size: 16, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Cơ chế Gia hạn Trượt (Sliding Session): Hệ thống tự động kéo dài thêm phiên làm việc nếu người dùng có thao tác trong vòng 1 giờ trước khi phiên hết hạn. Kỹ thuật viên không bị ngắt kết nối đột ngột giữa chừng khi đang trực ca.',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          Text(
            'Chọn thời lượng phiên mặc định:',
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),

          // Preset Chips
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _presetHours.map((hours) {
              final isSelected = _selectedHours == hours;
              return InkWell(
                onTap: () {
                  setState(() {
                    _selectedHours = hours;
                    _customHoursController.text = hours.toString();
                  });
                },
                borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
                child: AnimatedContainer(
                  duration: AppDesignTokens.fast,
                  curve: AppDesignTokens.easeOut,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? colors.primary.withValues(alpha: 0.12)
                        : colors.surfaceDark,
                    borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
                    border: Border.all(
                      color: isSelected ? colors.primary : colors.border,
                      width: isSelected ? 1.5 : 1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isSelected) ...[
                        Icon(Icons.check_circle_rounded, size: 15, color: colors.primary),
                        const SizedBox(width: 6),
                      ],
                      Flexible(child: Text(
                        _formatHoursLabel(hours),
                        style: TextStyle(
                          color: isSelected ? colors.primary : colors.textPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          fontFeatures: AppDesignTokens.tabular,
                        ),
                      )),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 16),

          // Custom Input & Action
          Builder(
            builder: (ctx) {
              final inputSection = Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Hoặc tùy chỉnh:',
                    style: TextStyle(color: colors.textSecondary, fontSize: 13),
                  ),
                  SizedBox(
                    width: 90,
                    child: TextField(
                      controller: _customHoursController,
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      style: AppDesignTokens.mono(
                        colors.textPrimary,
                        size: 13,
                        weight: FontWeight.w500,
                      ),
                      onChanged: (val) {
                        final parsed = int.tryParse(val);
                        if (parsed != null && _presetHours.contains(parsed)) {
                          setState(() => _selectedHours = parsed);
                        } else {
                          setState(() => _selectedHours = -1);
                        }
                      },
                      decoration: InputDecoration(
                        suffixText: 'giờ',
                        suffixStyle: TextStyle(color: colors.textSecondary, fontSize: 11),
                        filled: true,
                        fillColor: colors.surfaceDark,
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
                          borderSide: BorderSide(color: colors.border),
                        ),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                      ),
                    ),
                  ),
                ],
              );

              final saveButton = ElevatedButton.icon(
                onPressed: _isSaving ? null : _saveSettings,
                icon: _isSaving
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.primaryButtonText,
                        ),
                      )
                    : const Icon(Icons.check_rounded, size: 16),
                label: Text(
                  _isSaving ? 'Đang lưu' : 'Lưu Thời Lượng Phiên',
                  style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: colors.primary,
                  foregroundColor: colors.primaryButtonText,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
                  ),
                ),
              );

              if (ctx.isCompact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    inputSection,
                    const SizedBox(height: 12),
                    saveButton,
                  ],
                );
              }

              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  inputSection,
                  saveButton,
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

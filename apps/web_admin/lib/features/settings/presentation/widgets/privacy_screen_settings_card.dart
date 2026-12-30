// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/network/dio_client.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';

class PrivacyScreenSettingsCard extends StatefulWidget {
  const PrivacyScreenSettingsCard({super.key});

  @override
  State<PrivacyScreenSettingsCard> createState() =>
      _PrivacyScreenSettingsCardState();
}

class _PrivacyScreenSettingsCardState extends State<PrivacyScreenSettingsCard> {
  static const String _defaultOrgTitle = 'Bệnh viện Đa khoa Khánh Hòa';
  static const String _defaultTemplate =
      '{name} thuộc {department} đang truy cập để sửa lỗi';
  static const String _defaultSubtitle =
      'Màn hình và thao tác tại máy tạm thời được khóa để bảo mật thông tin công việc. Mọi thao tác sẽ tự khôi phục ngay khi phiên hỗ trợ kết thúc.';
  static const String _defaultDept = 'Tổ CNTT';

  bool _isLoading = true;
  bool _isSaving = false;
  bool _isResetting = false;
  bool _enabled = true;
  String _autoEnableMode = 'manual';

  late final TextEditingController _orgTitleController;
  late final TextEditingController _templateController;
  late final TextEditingController _subtitleController;
  late final TextEditingController _defaultDeptController;

  @override
  void initState() {
    super.initState();
    _orgTitleController = TextEditingController(text: _defaultOrgTitle);
    _templateController = TextEditingController(text: _defaultTemplate);
    _subtitleController = TextEditingController(text: _defaultSubtitle);
    _defaultDeptController = TextEditingController(text: _defaultDept);
    _loadSettings();
  }

  @override
  void dispose() {
    _orgTitleController.dispose();
    _templateController.dispose();
    _subtitleController.dispose();
    _defaultDeptController.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    setState(() => _isLoading = true);
    try {
      final client = getIt<DioClient>();
      final resp = await client.dio.get('/admin/settings/privacy-screen');
      final data = resp.data as Map<String, dynamic>;
      final inner = (data['data'] as Map<String, dynamic>?) ?? data;

      _enabled = inner['enabled'] != false;
      _orgTitleController.text =
          inner['organization_title']?.toString().isNotEmpty == true
              ? inner['organization_title'].toString()
              : _defaultOrgTitle;
      _templateController.text =
          inner['message_template']?.toString().isNotEmpty == true
              ? inner['message_template'].toString()
              : _defaultTemplate;
      _subtitleController.text =
          inner['subtitle']?.toString().isNotEmpty == true
              ? inner['subtitle'].toString()
              : _defaultSubtitle;
      _defaultDeptController.text =
          inner['default_department']?.toString().isNotEmpty == true
              ? inner['default_department'].toString()
              : _defaultDept;
      final mode = inner['auto_enable_mode']?.toString() ?? 'manual';
      _autoEnableMode =
          (mode == 'vip_only' || mode == 'all') ? mode : 'manual';
    } catch (_) {
      // Keep defaults if settings endpoint has not been configured yet
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _saveSettings() async {
    setState(() => _isSaving = true);
    try {
      final client = getIt<DioClient>();
      final resp = await client.dio.post(
        '/admin/settings/privacy-screen',
        data: {
          'enabled': _enabled,
          'organization_title': _orgTitleController.text.trim(),
          'message_template': _templateController.text.trim(),
          'subtitle': _subtitleController.text.trim(),
          'default_department': _defaultDeptController.text.trim(),
          'auto_enable_mode': _autoEnableMode,
        },
      );
      final data = resp.data as Map<String, dynamic>;
      final inner = (data['data'] as Map<String, dynamic>?) ?? {};
      if (mounted) {
        if (inner.isNotEmpty) {
          _applyPayload(inner);
        }
        AppToast.success(
          context,
          title: 'Lưu cấu hình thành công',
          description: data['message']?.toString() ??
              'Đã cập nhật nội dung màn hình bảo mật toàn viện',
        );
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(
          context,
          title: 'Lỗi cập nhật',
          description: 'Không thể lưu cấu hình màn hình bảo mật: $e',
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _resetSettings() async {
    setState(() => _isResetting = true);
    try {
      final client = getIt<DioClient>();
      final resp =
          await client.dio.post('/admin/settings/privacy-screen/reset');
      final data = resp.data as Map<String, dynamic>;
      final inner = (data['data'] as Map<String, dynamic>?) ?? {};
      if (mounted) {
        _applyPayload(inner);
        AppToast.info(
          context,
          title: 'Đã khôi phục mặc định',
          description: 'Màn hình bảo mật đã trở về mẫu chuẩn của bệnh viện',
        );
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(
          context,
          title: 'Lỗi khôi phục',
          description: 'Không thể đặt lại cấu hình: $e',
        );
      }
    } finally {
      if (mounted) setState(() => _isResetting = false);
    }
  }

  void _applyPayload(Map<String, dynamic> inner) {
    setState(() {
      _enabled = inner['enabled'] != false;
      _orgTitleController.text =
          inner['organization_title']?.toString() ?? _defaultOrgTitle;
      _templateController.text =
          inner['message_template']?.toString() ?? _defaultTemplate;
      _subtitleController.text =
          inner['subtitle']?.toString() ?? _defaultSubtitle;
      _defaultDeptController.text =
          inner['default_department']?.toString() ?? _defaultDept;
      final mode = inner['auto_enable_mode']?.toString() ?? 'manual';
      _autoEnableMode =
          (mode == 'vip_only' || mode == 'all') ? mode : 'manual';
    });
  }

  void _insertToken(String token) {
    final current = _templateController.text;
    final selection = _templateController.selection;
    final start =
        selection.isValid && selection.start >= 0 ? selection.start : current.length;
    final end =
        selection.isValid && selection.end >= 0 ? selection.end : current.length;
    final updated = current.replaceRange(start, end, token);
    _templateController.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: start + token.length),
    );
    setState(() {});
  }

  String _renderPreviewMessage() {
    String sampleName = 'Nguyễn Trọng Hà';
    String sampleUsername = 'ha_cntt';
    String sampleDept = _defaultDeptController.text.trim().isNotEmpty
        ? _defaultDeptController.text.trim()
        : _defaultDept;

    try {
      final authState = context.read<AuthBloc>().state;
      if (authState is AuthAuthenticated) {
        if (authState.userInfo.effectiveDisplayName.isNotEmpty) {
          sampleName = authState.userInfo.effectiveDisplayName;
        }
        if (authState.userInfo.effectiveUsername.isNotEmpty) {
          sampleUsername = authState.userInfo.effectiveUsername;
        }
        if (authState.userInfo.department.trim().isNotEmpty) {
          sampleDept = authState.userInfo.department.trim();
        }
      }
    } catch (_) {
      // Optional in standalone widget tests without AuthBloc
    }

    final template = _templateController.text.trim().isNotEmpty
        ? _templateController.text.trim()
        : _defaultTemplate;

    return template
        .replaceAll('{name}', sampleName)
        .replaceAll('{username}', sampleUsername)
        .replaceAll('{department}', sampleDept)
        .replaceAll('{hostname}', 'PC-KETOAN-02');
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
              Icon(Icons.shield_outlined,
                  color: colors.textSecondary, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Màn hình bảo mật khi điều khiển (Privacy Screen)',
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Tùy chỉnh nội dung thông báo che màn hình thiết bị khi kỹ thuật viên hỗ trợ từ xa',
                      style:
                          TextStyle(color: colors.textSecondary, fontSize: 12),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _enabled,
                activeThumbColor: colors.primary,
                onChanged: (val) => setState(() => _enabled = val),
              ),
            ],
          ),
          Divider(color: colors.border, height: 24),

          if (context.isCompact)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildFormColumn(colors),
                const SizedBox(height: 16),
                _buildLivePreview(colors),
              ],
            )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 6, child: _buildFormColumn(colors)),
                const SizedBox(width: 20),
                Expanded(flex: 5, child: _buildLivePreview(colors)),
              ],
            ),

          const SizedBox(height: 16),
          Divider(color: colors.border, height: 1),
          const SizedBox(height: 16),

          Wrap(
            alignment: WrapAlignment.end,
            spacing: 12,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.border),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.circular(AppDesignTokens.radiusControl),
                  ),
                ),
                icon: _isResetting
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.restart_alt_rounded, size: 18),
                label: Text(
                    _isResetting ? 'Đang đặt lại...' : 'Khôi phục mặc định'),
                onPressed: (_isSaving || _isResetting) ? null : _resetSettings,
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: colors.primary,
                  foregroundColor: colors.primaryButtonText,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.circular(AppDesignTokens.radiusControl),
                  ),
                ),
                icon: _isSaving
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.primaryButtonText,
                        ),
                      )
                    : const Icon(Icons.save_outlined, size: 18),
                label: Text(_isSaving ? 'Đang lưu...' : 'Lưu cấu hình'),
                onPressed: (_isSaving || _isResetting) ? null : _saveSettings,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFormColumn(AppColorPalette colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _orgTitleController,
          onChanged: (_) => setState(() {}),
          style: TextStyle(color: colors.textPrimary, fontSize: 13),
          decoration: const InputDecoration(
            labelText: 'Tên đơn vị / Tiêu đề đầu thẻ',
            hintText: _defaultOrgTitle,
            isDense: true,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _templateController,
          onChanged: (_) => setState(() {}),
          minLines: 2,
          maxLines: 3,
          style: TextStyle(color: colors.textPrimary, fontSize: 13),
          decoration: const InputDecoration(
            labelText: 'Mẫu thông điệp chính',
            hintText: _defaultTemplate,
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Chèn biến nhanh:',
              style: TextStyle(color: colors.textMuted, fontSize: 11),
            ),
            for (final token in const [
              '{name}',
              '{username}',
              '{department}',
              '{hostname}',
            ])
              InkWell(
                onTap: () => _insertToken(token),
                borderRadius:
                    BorderRadius.circular(AppDesignTokens.radiusTag),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: colors.surfaceDark,
                    borderRadius:
                        BorderRadius.circular(AppDesignTokens.radiusTag),
                    border: Border.all(color: colors.border),
                  ),
                  child: Text(
                    token,
                    style: AppDesignTokens.mono(
                      colors.primary,
                      size: 11,
                      weight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _defaultDeptController,
          onChanged: (_) => setState(() {}),
          style: TextStyle(color: colors.textPrimary, fontSize: 13),
          decoration: const InputDecoration(
            labelText: 'Khoa / Đơn vị mặc định',
            hintText: 'Tổ CNTT',
            helperText:
                'Áp dụng khi tài khoản kỹ thuật viên chưa khai báo Khoa/Đơn vị',
            isDense: true,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _subtitleController,
          onChanged: (_) => setState(() {}),
          minLines: 2,
          maxLines: 3,
          style: TextStyle(color: colors.textPrimary, fontSize: 13),
          decoration: const InputDecoration(
            labelText: 'Thông báo phụ',
            hintText: _defaultSubtitle,
            isDense: true,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Chế độ kích hoạt màn hình bảo mật:',
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _buildModeChip(
              colors: colors,
              value: 'manual',
              label: 'Thủ công (Nút thanh công cụ)',
            ),
            _buildModeChip(
              colors: colors,
              value: 'vip_only',
              label: 'Tự động cho máy VIP',
            ),
            _buildModeChip(
              colors: colors,
              value: 'all',
              label: 'Tự động cho mọi máy',
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildModeChip({
    required AppColorPalette colors,
    required String value,
    required String label,
  }) {
    final isSelected = _autoEnableMode == value;
    return InkWell(
      onTap: () => setState(() => _autoEnableMode = value),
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
              Icon(Icons.check_circle_rounded,
                  size: 15, color: colors.primary),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isSelected ? colors.primary : colors.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLivePreview(AppColorPalette colors) {
    final orgTitle = _orgTitleController.text.trim().isNotEmpty
        ? _orgTitleController.text.trim()
        : _defaultOrgTitle;
    final renderedMessage = _renderPreviewMessage();
    final subtitle = _subtitleController.text.trim().isNotEmpty
        ? _subtitleController.text.trim()
        : _defaultSubtitle;

    const canvasBg = Color(0xFF0F141B);
    const cardBg = Color(0xFF161D27);
    const footerBg = Color(0xFF111720);
    const borderHairline = Color(0xFF273242);
    const clinicalTeal = Color(0xFF0D9488);
    const tealLight = Color(0xFF2AB5A3);
    const liveGreen = Color(0xFF10B981);
    const textMain = Color(0xFFF8FAFC);
    const textMuted = Color(0xFF94A3B8);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.desktop_windows_outlined,
                size: 16, color: colors.textSecondary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Xem trước màn hình trên máy trạm',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: canvasBg,
              border: Border.all(color: borderHairline),
              borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 3px top accent bar
                Container(height: 3, color: clinicalTeal),
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Container(
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: borderHairline),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF122B2B),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                      color: const Color(0xFF1E4D4A)),
                                ),
                                child: const Icon(
                                  Icons.local_hospital_outlined,
                                  color: tealLight,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      orgTitle,
                                      style: const TextStyle(
                                        color: textMain,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    const Text(
                                      'Hệ thống hỗ trợ kỹ thuật từ xa',
                                      style: TextStyle(
                                        color: textMuted,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Flexible(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF112720),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(
                                      color: const Color(0xFF1F4D3E)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: const BoxDecoration(
                                        color: liveGreen,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    const Flexible(
                                      child: Text(
                                        'Đang bảo mật',
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: liveGreen,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              ),
                            ],
                          ),
                        ),
                        const Divider(color: borderHairline, height: 1),
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                renderedMessage,
                                style: const TextStyle(
                                  color: textMain,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  height: 1.4,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                subtitle,
                                style: const TextStyle(
                                  color: textMuted,
                                  fontSize: 11,
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 10),
                          decoration: const BoxDecoration(
                            color: footerBg,
                            border: Border(
                              top: BorderSide(color: borderHairline),
                            ),
                            borderRadius: BorderRadius.only(
                              bottomLeft: Radius.circular(11),
                              bottomRight: Radius.circular(11),
                            ),
                          ),
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              Text(
                                'PC-KETOAN-02 · 14:25',
                                style: AppDesignTokens.mono(
                                  textMuted,
                                  size: 10,
                                  weight: FontWeight.w400,
                                ),
                              ),
                              Wrap(
                                spacing: 4,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  _buildKeycap('Ctrl+P'),
                                  const Text(
                                    'Tắt',
                                    style: TextStyle(
                                        color: textMuted, fontSize: 10),
                                  ),
                                  const SizedBox(width: 4),
                                  _buildKeycap('Ctrl+Alt+Del'),
                                  const Text(
                                    'Khẩn cấp',
                                    style: TextStyle(
                                        color: textMuted, fontSize: 10),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildKeycap(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: Text(
        text,
        style: AppDesignTokens.mono(
          const Color(0xFFCBD5E1),
          size: 10,
          weight: FontWeight.w500,
        ),
      ),
    );
  }
}

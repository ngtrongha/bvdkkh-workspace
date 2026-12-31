// Copyright (c) 2026 BVDKKH Workspace. All rights reserved.

import 'package:material_ui/material_ui.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../data/repositories/device_repository.dart';

/// Looks up the active `User ↔ Device` IPC-signed workstation binding for any
/// staff UUID via `GET /api/v1/users/{id}/active-device`.
class UserDeviceBindingCard extends StatefulWidget {
  final DeviceRepository? repository;
  final void Function(String deviceCode)? onConnectDevice;
  final bool canControl;
  final bool compact;

  const UserDeviceBindingCard({
    super.key,
    this.repository,
    this.onConnectDevice,
    this.canControl = false,
    this.compact = false,
  });

  @override
  State<UserDeviceBindingCard> createState() => _UserDeviceBindingCardState();
}

class _UserDeviceBindingCardState extends State<UserDeviceBindingCard> {
  final TextEditingController _userIdController = TextEditingController();
  bool _loading = false;
  bool _searched = false;
  ActiveDeviceBinding? _binding;

  @override
  void dispose() {
    _userIdController.dispose();
    super.dispose();
  }

  Future<void> _lookup() async {
    final userId = _userIdController.text.trim();
    if (userId.isEmpty) return;
    setState(() {
      _loading = true;
      _searched = true;
      _binding = null;
    });
    final repo = widget.repository ?? getIt<DeviceRepository>();
    final result = await repo.getUserActiveDevice(userId);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _binding = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final binding = _binding;
    final isCompact = widget.compact;

    final lookupField = TextField(
      key: const Key('binding_user_id_field'),
      controller: _userIdController,
      style: TextStyle(fontSize: 13, color: colors.textPrimary),
      decoration: InputDecoration(
        isDense: true,
        hintText: isCompact ? 'UUID nhân viên...' : 'Nhập UUID nhân viên...',
        prefixIcon: const Icon(Icons.badge_outlined, size: 16),
        prefixIconConstraints: isCompact
            ? const BoxConstraints(minWidth: 32, minHeight: 32)
            : null,
        contentPadding: isCompact
            ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
            : null,
      ),
      onSubmitted: (_) => _lookup(),
    );

    final lookupButton = FilledButton.icon(
      key: const Key('binding_lookup_button'),
      onPressed: _loading ? null : _lookup,
      style: isCompact
          ? FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              minimumSize: const Size(0, 34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            )
          : null,
      icon: _loading
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.search_rounded, size: 16),
      label: const Text('Tra cứu'),
    );

    final cardContent = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          isCompact ? CrossAxisAlignment.start : CrossAxisAlignment.stretch,
      children: [
        if (isCompact)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.link_rounded, color: colors.primary, size: 16),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  'Liên kết NV - Máy',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(width: 190, child: lookupField),
              const SizedBox(width: 8),
              lookupButton,
            ],
          )
        else
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.link_rounded, color: colors.primary, size: 18),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Liên kết Nhân viên',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Icon(
                      Icons.swap_horiz_rounded,
                      color: colors.textSecondary,
                      size: 16,
                    ),
                  ),
                  Flexible(
                    child: Text(
                      'Máy trạm (Ed25519 IPC)',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: lookupField,
                  ),
                  lookupButton,
                ],
              ),
            ],
          ),
        if (_searched && !_loading) ...[
          const SizedBox(height: 8),
          if (binding == null)
            Text(
              'Không tìm thấy máy trạm đang liên kết cho nhân viên này.',
              style: TextStyle(fontSize: 12, color: colors.textSecondary),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: colors.surfaceDark,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.border),
              ),
              child: Wrap(
                spacing: 16,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: binding.isOnline
                              ? colors.success
                              : colors.textMuted,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${binding.hostname.isNotEmpty ? binding.hostname : binding.deviceCode} (${binding.deviceCode})',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: colors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  if (binding.isVip)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: colors.danger.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: colors.danger.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Text(
                        'VIP',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: colors.danger,
                        ),
                      ),
                    ),
                  Text(
                    'Hết hạn: ${binding.expiresAt}',
                    style: TextStyle(
                      fontSize: 11,
                      color: colors.textSecondary,
                    ),
                  ),
                  if (widget.canControl &&
                      binding.isOnline &&
                      widget.onConnectDevice != null)
                    FilledButton.tonalIcon(
                      key: const Key('binding_connect_button'),
                      onPressed: () =>
                          widget.onConnectDevice!(binding.deviceCode),
                      icon: const Icon(Icons.cast_connected_rounded, size: 16),
                      label: const Text('Điều khiển máy này'),
                    ),
                ],
              ),
            ),
        ],
      ],
    );

    return Container(
      width: isCompact ? null : double.infinity,
      constraints: isCompact ? const BoxConstraints(maxWidth: 500) : null,
      margin: isCompact ? EdgeInsets.zero : const EdgeInsets.only(bottom: 12),
      padding: EdgeInsets.symmetric(
        horizontal: isCompact ? 10 : 16,
        vertical: isCompact ? 6 : 12,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        border: Border.all(color: colors.border),
      ),
      child: cardContent,
    );
  }
}

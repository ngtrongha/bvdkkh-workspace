import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../remote/presentation/remote_dialogs.dart';
import '../../remote/presentation/remote_stitch_colors.dart';
import '../../remote/providers/local_host_provider.dart';
import '../../remote/providers/remote_client_prefs_provider.dart';

class RemoteGeneralSettingsTab extends ConsumerWidget {
  const RemoteGeneralSettingsTab({super.key, required this.onNotify});

  final ValueChanged<String> onNotify;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(localHostProvider);
    final hostCtrl = ref.read(localHostProvider.notifier);
    final locked = status.uiLocked;
    final p = context.palette;

    void patch(Map<String, dynamic> data) {
      final ok = hostCtrl.updateHostSettings(data);
      if (!ok) {
        onNotify(ref.read(localHostProvider).error ?? 'Không thể lưu cấu hình.');
      }
    }

    return Theme(
      data: Theme.of(context).copyWith(
        switchTheme: RemoteStitchColors.switchTheme(context),
        colorScheme: Theme.of(context).colorScheme.copyWith(
          primary: RemoteStitchColors.clinicalTeal,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _RemoteLockHeader(status: status, onNotify: onNotify),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Dịch vụ nền BVDKKH-Workspace',
          subtitle: status.serviceRunning
              ? 'Dịch vụ đang chạy (${status.version.isNotEmpty ? 'v${status.version}' : 'LAN'}) · ID: ${formatDeviceCode(status.deviceCode)}'
              : (status.connected
                    ? 'Đã kết nối host cục bộ · ID: ${formatDeviceCode(status.deviceCode)}'
                    : 'Chưa kết nối tới dịch vụ nền workspace-host.'),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: hostCtrl.refresh,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Làm mới trạng thái'),
                ),
                OutlinedButton.icon(
                  onPressed: status.connected
                      ? () {
                          final ok = hostCtrl.syncWallpaper();
                          onNotify(
                            ok
                                ? 'Đã gửi lệnh đồng bộ hình nền.'
                                : 'Không thể đồng bộ hình nền.',
                          );
                        }
                      : null,
                  icon: const Icon(Icons.wallpaper_outlined, size: 16),
                  label: const Text('Đồng bộ hình nền'),
                ),
              ],
            ),
            const Divider(height: 20),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Khởi động cùng Windows'),
              subtitle: const Text('Tự động mở dịch vụ nền khi máy trạm bật nguồn'),
              value: status.boolSetting('start_on_boot', fallback: true),
              onChanged: status.connected && !locked
                  ? (v) => patch({'start_on_boot': v})
                  : null,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Thu nhỏ xuống khay hệ thống khi đóng cửa sổ'),
              value: status.boolSetting('close_to_tray', fallback: true),
              onChanged: status.connected && !locked
                  ? (v) => patch({'close_to_tray': v})
                  : null,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Giữ màn hình sáng khi có kết nối đến'),
              value: status.boolSetting('keep_awake_incoming', fallback: true),
              onChanged: status.connected && !locked
                  ? (v) => patch({'keep_awake_incoming': v})
                  : null,
            ),
          ],
        ),
        const SizedBox(height: 16),
        _SectionCard(
          title: 'Bộ giải mã, Ghi hình & Hình nền máy trạm',
          children: [
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Bật tăng tốc phần cứng (Hardware Codec)'),
              value: status.boolSetting('enable_hwcodec', fallback: true),
              onChanged: status.connected && !locked
                  ? (v) => patch({'enable_hwcodec': v})
                  : null,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Chụp màn hình DirectX (DXGI)'),
              value: status.boolSetting('directx_capture', fallback: true),
              onChanged: status.connected && !locked
                  ? (v) => patch({'directx_capture': v})
                  : null,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Tự động điều chỉnh bitrate (Adaptive Bitrate)'),
              value: status.boolSetting('adaptive_bitrate', fallback: true),
              onChanged: status.connected && !locked
                  ? (v) => patch({'adaptive_bitrate': v})
                  : null,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Ẩn hình nền khi có phiên điều khiển'),
              value: status.boolSetting('remove_wallpaper_on_session'),
              onChanged: status.connected && !locked
                  ? (v) => patch({'remove_wallpaper_on_session': v})
                  : null,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Tự động ghi hình phiên kết nối đến'),
              value: status.boolSetting('auto_record_incoming'),
              onChanged: status.connected && !locked
                  ? (v) => patch({'auto_record_incoming': v})
                  : null,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Cập nhật hình nền định danh khi khởi động'),
              value: status.boolSetting(
                'wallpaper_update_on_startup',
                fallback: true,
              ),
              onChanged: status.connected && !locked
                  ? (v) => patch({'wallpaper_update_on_startup': v})
                  : null,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Khóa hình nền máy trạm'),
              value: status.boolSetting('wallpaper_lock'),
              onChanged: status.connected && !locked
                  ? (v) => patch({'wallpaper_lock': v})
                  : null,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Tự động cập nhật từ máy chủ LAN'),
              value: status.boolSetting('auto_update', fallback: true),
              onChanged: status.connected && !locked
                  ? (v) => patch({'auto_update': v})
                  : null,
            ),
            if (!status.connected)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  status.error ?? 'Dịch vụ nền chưa phản hồi IPC.',
                  style: TextStyle(fontSize: 12, color: p.crimsonInk),
                ),
              ),
          ],
        ),
      ],
      ),
    );
  }
}

class RemoteSecuritySettingsTab extends HookConsumerWidget {
  const RemoteSecuritySettingsTab({super.key, required this.onNotify});

  final ValueChanged<String> onNotify;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(localHostProvider);
    final hostCtrl = ref.read(localHostProvider.notifier);
    final locked = status.uiLocked;
    final canEdit = status.connected && !locked;

    final ipWlCtrl = useTextEditingController(
      text: status.stringListSetting('ip_whitelist').join(', '),
    );
    final idWlCtrl = useTextEditingController(
      text: status.stringListSetting('id_whitelist').join(', '),
    );
    final directPortCtrl = useTextEditingController(
      text: status.intSetting('direct_access_port', fallback: 21129).toString(),
    );
    final idleMinCtrl = useTextEditingController(
      text: status.intSetting('auto_disconnect_minutes', fallback: 10).toString(),
    );

    void patch(Map<String, dynamic> data, [String? successMsg]) {
      final ok = hostCtrl.updateHostSettings(data);
      if (ok && successMsg != null) {
        onNotify(successMsg);
      } else if (!ok) {
        onNotify(ref.read(localHostProvider).error ?? 'Không thể lưu cấu hình.');
      }
    }

    const permItems = <(String key, String label, bool def)>[
      ('allow_keyboard', 'Cho phép điều khiển chuột và bàn phím', true),
      ('allow_clipboard', 'Cho phép đồng bộ Clipboard', true),
      ('allow_file_transfer', 'Cho phép truyền tệp tin', true),
      ('allow_audio', 'Cho phép truyền âm thanh', true),
      ('allow_remote_printer', 'Cho phép in ấn từ xa', true),
      ('allow_remote_restart', 'Cho phép khởi động lại máy từ xa', true),
      ('allow_record_session', 'Cho phép ghi hình phiên làm việc', true),
      ('allow_block_input', 'Cho phép khóa thao tác người dùng từ xa', true),
      ('allow_privacy_mode', 'Cho phép bật màn hình riêng tư', true),
      ('allow_remote_config', 'Cho phép chỉnh sửa cấu hình từ xa', false),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _RemoteLockHeader(status: status, onNotify: onNotify),
        const SizedBox(height: 16),
        _SectionCard(
          title: 'Quyền truy cập phiên kết nối đến',
          children: [
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: const {'custom', 'full', 'view'}
                      .contains(status.permissionProfile)
                  ? status.permissionProfile
                  : 'custom',
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Hồ sơ quyền mặc định',
              ),
              items: const [
                DropdownMenuItem(value: 'custom', child: Text('Tùy chỉnh')),
                DropdownMenuItem(value: 'full', child: Text('Toàn quyền')),
                DropdownMenuItem(
                  value: 'view',
                  child: Text('Chỉ xem màn hình'),
                ),
              ],
              onChanged: canEdit
                  ? (v) {
                      if (v != null) patch({'permission_profile': v});
                    }
                  : null,
            ),
            const SizedBox(height: 8),
            for (final item in permItems)
              SwitchListTile(
                key: Key('host_perm_${item.$1}'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(item.$2),
                value: status.boolSetting(item.$1, fallback: item.$3),
                onChanged: canEdit ? (v) => patch({item.$1: v}) : null,
              ),
          ],
        ),
        const SizedBox(height: 16),
        _SectionCard(
          title: 'Mật khẩu & Xác nhận kết nối',
          children: [
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: const {'both', 'password_only', 'click_only'}
                      .contains(status.accessMode)
                  ? status.accessMode
                  : 'both',
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Chế độ chấp nhận kết nối',
              ),
              items: const [
                DropdownMenuItem(
                  value: 'both',
                  child: Text('Chấp nhận qua mật khẩu hoặc xác nhận trực tiếp'),
                ),
                DropdownMenuItem(
                  value: 'password_only',
                  child: Text('Chỉ chấp nhận qua mật khẩu'),
                ),
                DropdownMenuItem(
                  value: 'click_only',
                  child: Text('Chỉ chấp nhận qua bấm nút xác nhận'),
                ),
              ],
              onChanged: canEdit
                  ? (v) {
                      if (v != null) hostCtrl.setAccessMode(v);
                    }
                  : null,
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: const {'one_time', 'permanent', 'both'}
                      .contains(status.passwordMode)
                  ? status.passwordMode
                  : 'both',
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Chế độ mật khẩu',
              ),
              items: const [
                DropdownMenuItem(
                  value: 'one_time',
                  child: Text('Chỉ sử dụng mật khẩu một lần'),
                ),
                DropdownMenuItem(
                  value: 'permanent',
                  child: Text('Chỉ sử dụng mật khẩu cố định'),
                ),
                DropdownMenuItem(
                  value: 'both',
                  child: Text('Sử dụng cả mật khẩu một lần và cố định'),
                ),
              ],
              onChanged: canEdit
                  ? (v) {
                      if (v != null) hostCtrl.setPasswordMode(v);
                    }
                  : null,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('Độ dài mật khẩu tạm: ', style: TextStyle(fontSize: 12)),
                for (final len in const [6, 8, 10, 12])
                  ChoiceChip(
                    label: Text('$len'),
                    selected:
                        status.intSetting('temp_password_len', fallback: 6) ==
                        len,
                    onSelected: canEdit
                        ? (_) => hostCtrl.setPasswordMode(
                            status.passwordMode,
                            tempLen: len,
                          )
                        : null,
                  ),
              ],
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Mật khẩu một lần chỉ gồm chữ số (0-9)'),
              value: status.boolSetting('numeric_temp_password'),
              onChanged: canEdit
                  ? (v) => hostCtrl.setPasswordMode(
                      status.passwordMode,
                      numericOnly: v,
                    )
                  : null,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: canEdit
                      ? () async {
                          final pw = await showDialog<String>(
                            context: context,
                            builder: (_) => SetFixedPasswordDialog(
                              hasExisting: status.hasCustomPassword,
                            ),
                          );
                          if (pw != null) {
                            final ok = hostCtrl.setFixedPassword(pw);
                            onNotify(
                              ok
                                  ? 'Đã cập nhật mật khẩu cố định.'
                                  : 'Không thể cập nhật mật khẩu cố định.',
                            );
                          }
                        }
                      : null,
                  icon: const Icon(Icons.password_outlined, size: 16),
                  label: const Text('Đặt / Đổi mật khẩu cố định'),
                ),
                OutlinedButton.icon(
                  onPressed: canEdit
                      ? () async {
                          final pin = await showDialog<String>(
                            context: context,
                            builder: (_) => const PrivacyUnlockPinDialog(),
                          );
                          if (pin != null) {
                            final ok = hostCtrl.setUnlockPin(pin);
                            onNotify(
                              ok
                                  ? 'Đã lưu PIN mở khóa màn hình riêng tư.'
                                  : 'Không thể lưu PIN màn hình riêng tư.',
                            );
                          }
                        }
                      : null,
                  icon: const Icon(Icons.pin_outlined, size: 16),
                  label: Text(
                    status.hasUnlockPin
                        ? 'Đổi PIN màn hình riêng tư'
                        : 'Đặt PIN màn hình riêng tư',
                  ),
                ),
              ],
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Kích hoạt màn hình riêng tư (Privacy Curtain)'),
              value: status.privacyCurtainActive,
              onChanged: status.connected
                  ? (v) => hostCtrl.setPrivacyCurtain(v)
                  : null,
            ),
          ],
        ),
        const SizedBox(height: 16),
        _SectionCard(
          title: 'Bảo mật LAN & Danh sách trắng (Whitelist)',
          children: [
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Cho phép phát hiện thiết bị trong mạng LAN'),
              value: status.boolSetting('allow_lan_discovery', fallback: true),
              onChanged: canEdit
                  ? (v) => patch({'allow_lan_discovery': v})
                  : null,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Cho phép kết nối trực tiếp qua IP nội bộ'),
              value: status.boolSetting('allow_direct_lan'),
              onChanged: canEdit ? (v) => patch({'allow_direct_lan': v}) : null,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                SizedBox(
                  width: 140,
                  child: TextField(
                    controller: directPortCtrl,
                    enabled: canEdit,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Cổng truy cập trực tiếp',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: canEdit
                      ? () {
                          final port = int.tryParse(directPortCtrl.text.trim());
                          if (port != null && port > 0 && port <= 65535) {
                            patch({
                              'direct_access_port': port,
                            }, 'Đã lưu cổng trực tiếp.');
                          }
                        }
                      : null,
                  child: const Text('Áp dụng'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Tự động ngắt phiên khi không thao tác'),
              value: status.boolSetting('auto_disconnect_enabled'),
              onChanged: canEdit
                  ? (v) => patch({'auto_disconnect_enabled': v})
                  : null,
            ),
            Row(
              children: [
                SizedBox(
                  width: 140,
                  child: TextField(
                    controller: idleMinCtrl,
                    enabled: canEdit,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Số phút tự ngắt',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: canEdit
                      ? () {
                          final mins = int.tryParse(idleMinCtrl.text.trim());
                          if (mins != null && mins > 0) {
                            patch({
                              'auto_disconnect_minutes': mins,
                            }, 'Đã lưu thời gian tự ngắt.');
                          }
                        }
                      : null,
                  child: const Text('Áp dụng'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ipWlCtrl,
              enabled: canEdit,
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Danh sách trắng IP (cách nhau dấu phẩy)',
                hintText: '172.16.3.10, 172.16.3.20',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: idWlCtrl,
              enabled: canEdit,
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Danh sách trắng ID thiết bị (cách nhau dấu phẩy)',
                hintText: '190313878, 123456789',
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonal(
                onPressed: canEdit
                    ? () {
                        final ips = ipWlCtrl.text
                            .split(',')
                            .map((s) => s.trim())
                            .where((s) => s.isNotEmpty)
                            .toList();
                        final ids = idWlCtrl.text
                            .split(',')
                            .map((s) => s.trim())
                            .where((s) => s.isNotEmpty)
                            .toList();
                        patch({
                          'ip_whitelist': ips,
                          'id_whitelist': ids,
                        }, 'Đã lưu danh sách trắng IP / ID.');
                      }
                    : null,
                child: const Text('Lưu danh sách trắng'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class RemoteDisplayNetworkPrinterTab extends HookConsumerWidget {
  const RemoteDisplayNetworkPrinterTab({super.key, required this.onNotify});

  final ValueChanged<String> onNotify;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(localHostProvider);
    final hostCtrl = ref.read(localHostProvider.notifier);
    final prefs = ref.watch(remoteClientPrefsProvider);
    final prefsCtrl = ref.read(remoteClientPrefsProvider.notifier);
    final printerCtrl = useTextEditingController(
      text: prefs.preferredPrinterName,
    );
    final locked = status.uiLocked;
    final canEditHost = status.connected && !locked;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionCard(
          title: 'Hiển thị mặc định khi điều khiển máy khác',
          children: [
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: prefs.viewMode,
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Kiểu hiển thị mặc định',
              ),
              items: const [
                DropdownMenuItem(
                  value: 'fit',
                  child: Text('Tự động vừa khung hình'),
                ),
                DropdownMenuItem(
                  value: 'original',
                  child: Text('Tỷ lệ gốc 1:1'),
                ),
              ],
              onChanged: (v) {
                if (v != null) prefsCtrl.update(viewMode: v);
              },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: prefs.scrollMode,
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Kiểu cuộn mặc định',
              ),
              items: const [
                DropdownMenuItem(value: 'auto', child: Text('Tự động cuộn')),
                DropdownMenuItem(
                  value: 'scrollbar',
                  child: Text('Thanh cuộn truyền thống'),
                ),
                DropdownMenuItem(
                  value: 'edge',
                  child: Text('Cuộn khi di chuột ra viền màn hình'),
                ),
              ],
              onChanged: (v) {
                if (v != null) prefsCtrl.update(scrollMode: v);
              },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: RemoteClientPrefs.normalizeQualityPreset(
                prefs.qualityPreset,
              ),
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Chất lượng hình ảnh mặc định',
              ),
              items: const [
                DropdownMenuItem(value: 'best', child: Text('Sắc nét')),
                DropdownMenuItem(value: 'balanced', child: Text('Cân bằng')),
                DropdownMenuItem(value: 'low', child: Text('Tốc độ cao')),
                DropdownMenuItem(
                  value: 'saver',
                  child: Text('Tiết kiệm mạng ngoài'),
                ),
                DropdownMenuItem(value: 'custom', child: Text('Tùy chỉnh')),
              ],
              onChanged: (v) {
                if (v == null) return;
                switch (v) {
                  case 'best':
                    prefsCtrl.update(
                      qualityPreset: v,
                      customFps: 60,
                      maxWidth: 0,
                    );
                  case 'balanced':
                    prefsCtrl.update(
                      qualityPreset: v,
                      customFps: 30,
                      maxWidth: 0,
                    );
                  case 'low':
                    prefsCtrl.update(
                      qualityPreset: v,
                      customFps: 15,
                      maxWidth: 1280,
                    );
                  case 'saver':
                    prefsCtrl.update(
                      qualityPreset: v,
                      customFps: 15,
                      maxWidth: 960,
                      adaptiveBitrate: true,
                    );
                  default:
                    prefsCtrl.update(qualityPreset: v);
                }
              },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: RemoteClientPrefs.normalizeCodec(
                prefs.preferredCodec,
              ),
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Bộ giải mã mặc định (Codec)',
              ),
              items: const [
                DropdownMenuItem(value: 'auto', child: Text('Tự động')),
                DropdownMenuItem(value: 'h264', child: Text('H.264')),
                DropdownMenuItem(value: 'h265', child: Text('H.265')),
                DropdownMenuItem(value: 'vp9', child: Text('VP9')),
                DropdownMenuItem(value: 'av1', child: Text('AV1')),
              ],
              onChanged: (v) {
                if (v != null) prefsCtrl.update(preferredCodec: v);
              },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: const {
                0,
                3840,
                2560,
                1920,
                1600,
                1280,
                960,
                720,
                640,
              }.contains(prefs.maxWidth)
                  ? prefs.maxWidth
                  : 0,
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Giới hạn chiều rộng nén mặc định (chỉ nén giảm)',
              ),
              items: const [
                DropdownMenuItem(value: 0, child: Text('Gốc (không nén giảm)')),
                DropdownMenuItem(value: 3840, child: Text('4K (3840px)')),
                DropdownMenuItem(value: 2560, child: Text('2K (2560px)')),
                DropdownMenuItem(value: 1920, child: Text('1080p (1920px)')),
                DropdownMenuItem(value: 1600, child: Text('900p (1600px)')),
                DropdownMenuItem(value: 1280, child: Text('720p (1280px)')),
                DropdownMenuItem(value: 960, child: Text('540p (960px)')),
                DropdownMenuItem(value: 720, child: Text('SD (720px)')),
                DropdownMenuItem(value: 640, child: Text('360p (640px)')),
              ],
              onChanged: (v) {
                if (v != null) prefsCtrl.update(maxWidth: v);
              },
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Độ nét hình ảnh mặc định',
                  style: TextStyle(fontSize: 13),
                ),
                Text(
                  '${prefs.customQuality}%',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            Slider(
              min: 10,
              max: 100,
              divisions: 18,
              value: prefs.customQuality.toDouble().clamp(10, 100),
              label: '${prefs.customQuality}%',
              onChanged: (v) => prefsCtrl.update(
                customQuality: v.round(),
                qualityPreset: 'custom',
              ),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Giới hạn khung hình (FPS)',
                  style: TextStyle(fontSize: 13),
                ),
                Text(
                  '${prefs.customFps} FPS',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            Slider(
              min: 5,
              max: 120,
              divisions: 23,
              value: prefs.customFps.toDouble().clamp(5, 120),
              label: '${prefs.customFps} FPS',
              onChanged: (v) => prefsCtrl.update(customFps: v.round()),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [15, 30, 60].map((fps) {
                return ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  label: Text('$fps FPS'),
                  selected: prefs.customFps == fps,
                  onSelected: (sel) {
                    if (sel) prefsCtrl.update(customFps: fps);
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Tự động thích ứng mạng ngoài (ABR)'),
              subtitle: const Text(
                'Tự giảm bitrate, FPS và độ phân giải khi mạng yếu',
              ),
              value: prefs.adaptiveBitrate,
              onChanged: (v) => prefsCtrl.update(adaptiveBitrate: v),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Tốc độ cuộn / trackpad',
                  style: TextStyle(fontSize: 13),
                ),
                Text(
                  '${prefs.trackpadSpeed}%',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            Slider(
              min: 50,
              max: 200,
              divisions: 15,
              value: prefs.trackpadSpeed.toDouble().clamp(50, 200),
              label: '${prefs.trackpadSpeed}%',
              onChanged: (v) => prefsCtrl.update(trackpadSpeed: v.round()),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Hiển thị con trỏ chuột từ xa'),
              value: prefs.showRemoteCursor,
              onChanged: (v) => prefsCtrl.update(showRemoteCursor: v),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Hiển thị thông số chất lượng (FPS / Ping)'),
              value: prefs.showQualityHud,
              onChanged: (v) => prefsCtrl.update(showQualityHud: v),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Khóa màn hình máy đích sau khi kết thúc phiên'),
              value: prefs.lockOnDisconnect,
              onChanged: (v) => prefsCtrl.update(lockOnDisconnect: v),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Tắt âm thanh mặc định khi bắt đầu phiên'),
              value: prefs.muteAudioOnConnect,
              onChanged: (v) => prefsCtrl.update(muteAudioOnConnect: v),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Tắt đồng bộ Clipboard khi điều khiển'),
              value: prefs.disableClipboardOnConnect,
              onChanged: (v) => prefsCtrl.update(disableClipboardOnConnect: v),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Khóa thao tác máy đích ngay khi kết nối'),
              value: prefs.blockInputOnConnect,
              onChanged: (v) => prefsCtrl.update(blockInputOnConnect: v),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Bật màn hình riêng tư ngay khi kết nối'),
              value: prefs.privacyCurtainOnConnect,
              onChanged: (v) => prefsCtrl.update(privacyCurtainOnConnect: v),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _SectionCard(
          title: 'Mạng Remote & Relay nội bộ (chỉ đọc cổng máy chủ)',
          children: [
            _ReadOnlyRow(
              label: 'Internal API',
              value: status.stringSetting(
                'api_internal',
                fallback: 'https://172.16.3.28',
              ),
            ),
            _ReadOnlyRow(
              label: 'Relay Host',
              value: status.stringSetting('relay_host', fallback: '172.16.3.28'),
            ),
            _ReadOnlyRow(
              label: 'TCP Signal / Relay',
              value:
                  '${status.intSetting('tcp_signal_port', fallback: 21126)} / ${status.intSetting('tcp_relay_port', fallback: 21127)}',
            ),
            _ReadOnlyRow(
              label: 'WebSocket Relay Port',
              value: '${status.intSetting('ws_relay_port', fallback: 21128)}',
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Ưu tiên dùng WebSocket Relay (WSS)'),
              value: status.boolSetting('use_websocket', fallback: true),
              onChanged: canEditHost
                  ? (v) => hostCtrl.updateHostSettings({'use_websocket': v})
                  : null,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Tắt UDP (chỉ dùng TCP / WSS)'),
              value: status.boolSetting('disable_udp'),
              onChanged: canEditHost
                  ? (v) => hostCtrl.updateHostSettings({'disable_udp': v})
                  : null,
            ),
          ],
        ),
        const SizedBox(height: 16),
        _SectionCard(
          title: 'Máy in từ xa (Remote Printing)',
          children: [
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Cho phép nhận và xử lý lệnh in từ xa'),
              value: status.boolSetting('allow_remote_printer', fallback: true),
              onChanged: canEditHost
                  ? (v) =>
                        hostCtrl.updateHostSettings({'allow_remote_printer': v})
                  : null,
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: prefs.incomingPrintMode,
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Xử lý lệnh in nhận đến',
              ),
              items: const [
                DropdownMenuItem(
                  value: 'ignore',
                  child: Text('Bỏ qua lệnh in đến'),
                ),
                DropdownMenuItem(
                  value: 'default',
                  child: Text('Sử dụng máy in mặc định của Windows'),
                ),
                DropdownMenuItem(
                  value: 'named',
                  child: Text('Sử dụng máy in được chỉ định'),
                ),
              ],
              onChanged: (v) {
                if (v != null) prefsCtrl.update(incomingPrintMode: v);
              },
            ),
            if (prefs.incomingPrintMode == 'named') ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: printerCtrl,
                      decoration: const InputDecoration(
                        isDense: true,
                        labelText: 'Tên máy in Windows',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () {
                      prefsCtrl.update(
                        preferredPrinterName: printerCtrl.text.trim(),
                      );
                      onNotify('Đã lưu tên máy in chỉ định.');
                    },
                    child: const Text('Lưu'),
                  ),
                ],
              ),
            ],
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Tự động in không cần hộp thoại xác nhận'),
              value: prefs.autoPrintWithoutDialog,
              onChanged: (v) => prefsCtrl.update(autoPrintWithoutDialog: v),
            ),
          ],
        ),
      ],
    );
  }
}

class _RemoteLockHeader extends ConsumerWidget {
  const _RemoteLockHeader({required this.status, required this.onNotify});

  final LocalHostStatus status;
  final ValueChanged<String> onNotify;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hostCtrl = ref.read(localHostProvider.notifier);
    final locked = status.uiLocked;
    final p = context.palette;
    final color = locked
        ? RemoteStitchColors.statusAmber
        : RemoteStitchColors.statusGreen;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                locked ? Icons.lock_outline : Icons.lock_open_outlined,
                color: color,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(
                locked
                    ? 'Cài đặt Remote đang khóa (bảo vệ máy trạm)'
                    : 'Cài đặt Remote đã mở khóa',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: p.inkPrimary,
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (locked)
                FilledButton.tonalIcon(
                  onPressed: status.connected
                      ? () async {
                          if (!status.hasTechPin) {
                            final ok = hostCtrl.setUiLocked(false);
                            onNotify(
                              ok
                                  ? 'Đã mở khóa cài đặt Remote.'
                                  : 'Không thể mở khóa.',
                            );
                            return;
                          }
                          final res = await showDialog<(String, String)>(
                            context: context,
                            builder: (_) => const TechPinDialog(isSetup: false),
                          );
                          if (res != null) {
                            final ok = hostCtrl.setUiLocked(false, pin: res.$2);
                            onNotify(
                              ok
                                  ? 'Đã mở khóa cài đặt Remote.'
                                  : (ref.read(localHostProvider).error ??
                                        'Mã PIN chưa đúng.'),
                            );
                          }
                        }
                      : null,
                  icon: const Icon(Icons.lock_open_outlined, size: 16),
                  label: const Text('Mở khóa'),
                )
              else
                OutlinedButton.icon(
                  onPressed: status.connected
                      ? () => hostCtrl.setUiLocked(true)
                      : null,
                  icon: const Icon(Icons.lock_outline, size: 16),
                  label: const Text('Khóa lại'),
                ),
              OutlinedButton.icon(
                onPressed: status.connected
                    ? () async {
                        final res = await showDialog<(String, String)>(
                          context: context,
                          builder: (_) => TechPinDialog(
                            isSetup: true,
                            requireCurrentPin: status.hasTechPin,
                          ),
                        );
                        if (res != null) {
                          final ok = hostCtrl.setTechPin(
                            currentPin: res.$1,
                            newPin: res.$2,
                          );
                          onNotify(
                            ok
                                ? 'Đã cập nhật PIN kỹ thuật.'
                                : (ref.read(localHostProvider).error ??
                                      'Không thể cập nhật PIN.'),
                          );
                        }
                      }
                    : null,
                icon: const Icon(Icons.pin_outlined, size: 16),
                label: Text(status.hasTechPin ? 'Đổi PIN KT' : 'Đặt PIN KT'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    this.subtitle,
    required this.children,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: p.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: p.inkPrimary,
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(
                subtitle!,
                style: TextStyle(fontSize: 12, color: p.inkSecondary),
              ),
            ],
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _ReadOnlyRow extends StatelessWidget {
  const _ReadOnlyRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 160,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: context.palette.inkSecondary,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: AppTheme.tabular(
                TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: context.palette.inkPrimary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../providers/remote_client_prefs_provider.dart';

class SetFixedPasswordDialog extends HookWidget {
  const SetFixedPasswordDialog({super.key, this.hasExisting = false});

  final bool hasExisting;

  @override
  Widget build(BuildContext context) {
    final pwCtrl = useTextEditingController();
    final confirmCtrl = useTextEditingController();
    final obscure = useState(true);
    final error = useState<String?>(null);

    void submit() {
      final pw = pwCtrl.text.trim();
      final confirm = confirmCtrl.text.trim();
      if (pw.length < 6) {
        error.value = 'Mật khẩu cố định phải có ít nhất 6 ký tự.';
        return;
      }
      if (pw != confirm) {
        error.value = 'Mật khẩu xác nhận không khớp.';
        return;
      }
      Navigator.of(context).pop(pw);
    }

    return AlertDialog(
      title: const Text('Đặt / Đổi mật khẩu cố định'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Mật khẩu cố định được băm lưu cục bộ trên dịch vụ nền máy trạm.',
              style: TextStyle(
                fontSize: 12,
                color: context.palette.inkSecondary,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: pwCtrl,
              obscureText: obscure.value,
              decoration: InputDecoration(
                labelText: 'Mật khẩu cố định mới (≥ 6 ký tự)',
                suffixIcon: IconButton(
                  icon: Icon(
                    obscure.value
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                  ),
                  onPressed: () => obscure.value = !obscure.value,
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: confirmCtrl,
              obscureText: obscure.value,
              onSubmitted: (_) => submit(),
              decoration: const InputDecoration(
                labelText: 'Xác nhận mật khẩu',
              ),
            ),
            if (error.value != null) ...[
              const SizedBox(height: 8),
              Text(
                error.value!,
                style: TextStyle(
                  fontSize: 12,
                  color: context.palette.crimsonInk,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (hasExisting)
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: context.palette.crimsonInk,
            ),
            onPressed: () => Navigator.of(context).pop(''),
            child: const Text('Xóa mật khẩu cố định'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton(onPressed: submit, child: const Text('Lưu mật khẩu')),
      ],
    );
  }
}

class TechPinDialog extends HookWidget {
  const TechPinDialog({
    super.key,
    required this.isSetup,
    this.requireCurrentPin = false,
  });

  final bool isSetup;
  final bool requireCurrentPin;

  @override
  Widget build(BuildContext context) {
    final currentCtrl = useTextEditingController();
    final pinCtrl = useTextEditingController();
    final error = useState<String?>(null);

    void submit() {
      final pin = pinCtrl.text.trim();
      if (pin.length < 4) {
        error.value = 'Mã PIN kỹ thuật phải có ít nhất 4 ký tự.';
        return;
      }
      Navigator.of(context).pop((currentCtrl.text.trim(), pin));
    }

    return AlertDialog(
      title: Text(isSetup ? 'Đặt / Đổi PIN kỹ thuật' : 'Mở khóa cài đặt Remote'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isSetup && requireCurrentPin) ...[
              TextField(
                controller: currentCtrl,
                obscureText: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Mã PIN kỹ thuật hiện tại',
                ),
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              controller: pinCtrl,
              autofocus: true,
              obscureText: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onSubmitted: (_) => submit(),
              decoration: InputDecoration(
                labelText: isSetup
                    ? 'Mã PIN mới (≥ 4 chữ số)'
                    : 'Nhập mã PIN kỹ thuật',
              ),
            ),
            if (error.value != null) ...[
              const SizedBox(height: 8),
              Text(
                error.value!,
                style: TextStyle(
                  fontSize: 12,
                  color: context.palette.crimsonInk,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: submit,
          child: Text(isSetup ? 'Lưu PIN' : 'Mở khóa'),
        ),
      ],
    );
  }
}

class PrivacyUnlockPinDialog extends HookWidget {
  const PrivacyUnlockPinDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final pinCtrl = useTextEditingController();
    final error = useState<String?>(null);

    void submit() {
      final pin = pinCtrl.text.trim();
      if (pin.length < 4) {
        error.value = 'Mã PIN mở khóa màn hình riêng tư phải có ít nhất 4 số.';
        return;
      }
      Navigator.of(context).pop(pin);
    }

    return AlertDialog(
      title: const Text('Đặt mã PIN mở khóa màn hình riêng tư'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: pinCtrl,
              autofocus: true,
              obscureText: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onSubmitted: (_) => submit(),
              decoration: const InputDecoration(
                labelText: 'Mã PIN mới (≥ 4 chữ số)',
              ),
            ),
            if (error.value != null) ...[
              const SizedBox(height: 8),
              Text(
                error.value!,
                style: TextStyle(
                  fontSize: 12,
                  color: context.palette.crimsonInk,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton(onPressed: submit, child: const Text('Lưu PIN')),
      ],
    );
  }
}

class WakeOnLanDialog extends HookWidget {
  const WakeOnLanDialog({super.key, this.initialMac = ''});

  final String initialMac;

  @override
  Widget build(BuildContext context) {
    final macCtrl = useTextEditingController(text: initialMac);
    final subnetCtrl = useTextEditingController(text: '172.16.255.255');
    final error = useState<String?>(null);

    void submit() {
      final mac = macCtrl.text.trim();
      final macRe = RegExp(r'^([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}$');
      if (!macRe.hasMatch(mac)) {
        error.value = 'Địa chỉ MAC không hợp lệ (VD: AA:BB:CC:DD:EE:FF).';
        return;
      }
      Navigator.of(context).pop((mac, subnetCtrl.text.trim()));
    }

    return AlertDialog(
      title: const Text('Bật máy từ xa (Wake-on-LAN)'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: macCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Địa chỉ MAC',
                hintText: 'AA:BB:CC:DD:EE:FF',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: subnetCtrl,
              onSubmitted: (_) => submit(),
              decoration: const InputDecoration(
                labelText: 'Broadcast LAN (tùy chọn)',
                hintText: '172.16.255.255',
              ),
            ),
            if (error.value != null) ...[
              const SizedBox(height: 8),
              Text(
                error.value!,
                style: TextStyle(
                  fontSize: 12,
                  color: context.palette.crimsonInk,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton.icon(
          onPressed: submit,
          icon: const Icon(Icons.power_settings_new_rounded, size: 16),
          label: const Text('Gửi gói WOL'),
        ),
      ],
    );
  }
}

class RemoteQualityDialog extends ConsumerWidget {
  const RemoteQualityDialog({super.key, required this.onApply});

  final void Function(RemoteClientPrefs prefs) onApply;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(remoteClientPrefsProvider);
    final ctrl = ref.read(remoteClientPrefsProvider.notifier);

    return AlertDialog(
      title: const Text('Chất lượng & Hiển thị phiên'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: prefs.qualityPreset,
                decoration: const InputDecoration(labelText: 'Mức chất lượng'),
                items: const [
                  DropdownMenuItem(
                    value: 'high',
                    child: Text('Chất lượng cao (Sắc nét)'),
                  ),
                  DropdownMenuItem(value: 'balanced', child: Text('Cân bằng')),
                  DropdownMenuItem(
                    value: 'fast',
                    child: Text('Tối ưu tốc độ phản hồi'),
                  ),
                  DropdownMenuItem(value: 'custom', child: Text('Tùy chỉnh')),
                ],
                onChanged: (v) {
                  if (v != null) ctrl.update(qualityPreset: v);
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: prefs.preferredCodec,
                decoration: const InputDecoration(labelText: 'Bộ giải mã (Codec)'),
                items: const [
                  DropdownMenuItem(value: 'auto', child: Text('Tự động')),
                  DropdownMenuItem(value: 'h264', child: Text('H.264')),
                  DropdownMenuItem(value: 'vp9', child: Text('VP9')),
                  DropdownMenuItem(value: 'av1', child: Text('AV1')),
                ],
                onChanged: (v) {
                  if (v != null) ctrl.update(preferredCodec: v);
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: prefs.viewMode,
                decoration: const InputDecoration(labelText: 'Kiểu hiển thị'),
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
                  if (v != null) ctrl.update(viewMode: v);
                },
              ),
              if (prefs.qualityPreset == 'custom') ...[
                const SizedBox(height: 12),
                Text('FPS mục tiêu: ${prefs.customFps}'),
                Slider(
                  min: 10,
                  max: 60,
                  divisions: 10,
                  value: prefs.customFps.toDouble().clamp(10, 60),
                  onChanged: (v) => ctrl.update(customFps: v.round()),
                ),
              ],
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Hiển thị con trỏ chuột từ xa'),
                value: prefs.showRemoteCursor,
                onChanged: (v) => ctrl.update(showRemoteCursor: v),
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Hiển thị thông số (FPS / Ping)'),
                value: prefs.showQualityHud,
                onChanged: (v) => ctrl.update(showQualityHud: v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Đóng'),
        ),
        FilledButton(
          onPressed: () {
            onApply(ref.read(remoteClientPrefsProvider));
            Navigator.of(context).pop();
          },
          child: const Text('Áp dụng'),
        ),
      ],
    );
  }
}

class DirectLanPasswordDialog extends HookWidget {
  const DirectLanPasswordDialog({
    super.key,
    required this.target,
    this.displayName = '',
    this.errorHint,
  });

  final String target;
  final String displayName;
  final String? errorHint;

  @override
  Widget build(BuildContext context) {
    final pwCtrl = useTextEditingController();
    final obscure = useState(true);
    final p = context.palette;
    final label = displayName.isNotEmpty ? '$displayName ($target)' : target;

    return AlertDialog(
      title: const Text('Xác thực kết nối trực tiếp LAN'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Máy đích: $label',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: p.inkPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Nhập mật khẩu phiên (1 lần hoặc cố định) của máy đích, '
              'hoặc bấm "Yêu cầu chấp nhận" để chờ người dùng máy đích bấm Đồng ý.',
              style: TextStyle(fontSize: 12, color: p.inkSecondary),
            ),
            if (errorHint != null && errorHint!.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: p.crimsonSoft,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: p.crimsonDot),
                ),
                child: Text(
                  errorHint!,
                  style: TextStyle(fontSize: 12, color: p.crimsonInk),
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              key: const Key('direct_lan_password_field'),
              controller: pwCtrl,
              autofocus: true,
              obscureText: obscure.value,
              onSubmitted: (_) => Navigator.of(context).pop(pwCtrl.text.trim()),
              decoration: InputDecoration(
                labelText: 'Mật khẩu phiên máy đích',
                suffixIcon: IconButton(
                  icon: Icon(
                    obscure.value
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                  ),
                  onPressed: () => obscure.value = !obscure.value,
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Hủy'),
        ),
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(''),
          child: const Text('Yêu cầu chấp nhận'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(pwCtrl.text.trim()),
          child: const Text('Kết nối'),
        ),
      ],
    );
  }
}

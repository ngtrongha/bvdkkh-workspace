import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../domain/remote_models.dart';
import '../providers/remote_client_prefs_provider.dart';
import 'remote_stitch_colors.dart';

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

class RemoteQualitySelection {
  const RemoteQualitySelection({
    required this.quality,
    required this.customQuality,
    required this.fps,
    required this.adaptiveBitrate,
    required this.maxWidth,
    required this.codec,
    this.resolution,
  });

  final String quality;
  final int customQuality;
  final int fps;
  final bool adaptiveBitrate;
  final int maxWidth;
  final String codec;
  final RemoteDisplayMode? resolution;
}

class RemoteQualityDialog extends ConsumerStatefulWidget {
  const RemoteQualityDialog({
    super.key,
    required this.initialQuality,
    required this.initialCustomQuality,
    required this.initialFps,
    required this.initialAdaptiveBitrate,
    required this.initialMaxWidth,
    required this.initialCodec,
    this.supportedCodecs = const [],
    this.peerCodecs = const [],
    this.activeCodec,
    this.codecHw = false,
    this.currentWidth = 0,
    this.currentHeight = 0,
    this.availableResolutions = const [],
    this.canChangeResolution = true,
    required this.onApplyQuality,
    this.onChangeResolution,
  });

  final String initialQuality;
  final int initialCustomQuality;
  final int initialFps;
  final bool initialAdaptiveBitrate;
  final int initialMaxWidth;
  final String initialCodec;
  final List<String> supportedCodecs;
  final List<String> peerCodecs;
  final String? activeCodec;
  final bool codecHw;
  final int currentWidth;
  final int currentHeight;
  final List<RemoteDisplayMode> availableResolutions;
  final bool canChangeResolution;
  final void Function(RemoteQualitySelection selection) onApplyQuality;
  final void Function(RemoteDisplayMode mode)? onChangeResolution;

  @override
  ConsumerState<RemoteQualityDialog> createState() =>
      _RemoteQualityDialogState();
}

class _RemoteQualityDialogState extends ConsumerState<RemoteQualityDialog> {
  static const List<(String id, String label)> _presets = [
    ('best', 'Sắc nét'),
    ('balanced', 'Cân bằng'),
    ('low', 'Tốc độ cao'),
    ('saver', 'Tiết kiệm mạng ngoài'),
    ('custom', 'Tùy chỉnh'),
  ];

  static const List<(String id, String label)> _codecs = [
    ('auto', 'Tự động'),
    ('h264', 'H.264'),
    ('h265', 'H.265'),
    ('vp9', 'VP9'),
    ('av1', 'AV1'),
  ];

  static const List<(int width, String label)> _maxWidthOptions = [
    (0, 'Gốc'),
    (3840, '4K (3840px)'),
    (2560, '2K (2560px)'),
    (1920, '1080p (1920px)'),
    (1600, '900p (1600px)'),
    (1280, '720p (1280px)'),
    (960, '540p (960px)'),
    (720, 'SD (720px)'),
    (640, '360p (640px)'),
  ];

  late String _quality;
  late double _customQuality;
  late double _fps;
  late bool _adaptiveBitrate;
  late int _maxWidth;
  late String _codec;
  RemoteDisplayMode? _selectedResolution;

  late String _viewMode;
  late bool _showRemoteCursor;
  late bool _showQualityHud;

  @override
  void initState() {
    super.initState();
    _quality = RemoteClientPrefs.normalizeQualityPreset(widget.initialQuality);
    _customQuality = widget.initialCustomQuality.toDouble().clamp(10, 100);
    _fps = widget.initialFps.toDouble().clamp(5, 120);
    _adaptiveBitrate = widget.initialAdaptiveBitrate;
    _maxWidth = widget.initialMaxWidth;
    _codec = RemoteClientPrefs.normalizeCodec(widget.initialCodec);
    if (widget.currentWidth > 0 && widget.currentHeight > 0) {
      _selectedResolution = RemoteDisplayMode(
        width: widget.currentWidth,
        height: widget.currentHeight,
      );
    }

    final prefs = ref.read(remoteClientPrefsProvider);
    _viewMode = prefs.viewMode;
    _showRemoteCursor = prefs.showRemoteCursor;
    _showQualityHud = prefs.showQualityHud;
  }

  bool _isCodecSupported(String codecId) {
    if (codecId == 'auto') return true;
    final lower = codecId.toLowerCase();
    if (widget.supportedCodecs.isNotEmpty) {
      final hasLocal = widget.supportedCodecs.any(
        (c) => c.toLowerCase() == lower,
      );
      if (!hasLocal) return false;
    }
    if (widget.peerCodecs.isNotEmpty) {
      final hasPeer = widget.peerCodecs.any((c) => c.toLowerCase() == lower);
      if (!hasPeer) return false;
    }
    return true;
  }

  void _selectPreset(String preset) {
    setState(() {
      _quality = preset;
      switch (preset) {
        case 'best':
          _fps = 60;
          _maxWidth = 0;
        case 'balanced':
          _fps = 30;
          _maxWidth = 0;
        case 'low':
          _fps = 15;
          _maxWidth = 1280;
        case 'saver':
          _fps = 15;
          _maxWidth = 960;
          _adaptiveBitrate = true;
      }
    });
  }

  List<RemoteDisplayMode> _sortedUniqueResolutions() {
    final seen = <RemoteDisplayMode>{};
    for (final mode in widget.availableResolutions) {
      if (mode.width > 0 && mode.height > 0) {
        seen.add(mode);
      }
    }
    final list = seen.toList()
      ..sort((a, b) {
        final byWidth = b.width.compareTo(a.width);
        return byWidth != 0 ? byWidth : b.height.compareTo(a.height);
      });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final teal = RemoteStitchColors.clinicalTeal;
    final resolutions = _sortedUniqueResolutions();
    final effectiveNativeWidth =
        _selectedResolution?.width ?? widget.currentWidth;
    final activeCodecUpper = (widget.activeCodec ?? '').trim().toUpperCase();
    final codecModeLabel = widget.codecHw ? 'Phần cứng (HW)' : 'Phần mềm (SW)';
    final currentRes = (widget.currentWidth > 0 && widget.currentHeight > 0)
        ? RemoteDisplayMode(
            width: widget.currentWidth,
            height: widget.currentHeight,
          )
        : null;

    return Theme(
      data: Theme.of(context).copyWith(
        colorScheme: Theme.of(context).colorScheme.copyWith(primary: teal),
        switchTheme: RemoteStitchColors.switchTheme(context),
      ),
      child: AlertDialog(
        title: const Text('Chất lượng & Hiển thị phiên'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Mức chất lượng',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _presets.map((entry) {
                      final (id, label) = entry;
                      return ChoiceChip(
                        label: Text(label),
                        selected: _quality == id,
                        onSelected: (sel) {
                          if (sel) _selectPreset(id);
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Bộ mã hóa video (Codec)',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _codecs.map((entry) {
                      final (id, label) = entry;
                      final supported = _isCodecSupported(id);
                      return ChoiceChip(
                        label: Text(label),
                        selected: _codec == id,
                        onSelected: supported
                            ? (sel) {
                                if (sel) setState(() => _codec = id);
                              }
                            : null,
                      );
                    }).toList(),
                  ),
                  if (activeCodecUpper.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Đang dùng: $activeCodecUpper ($codecModeLabel)',
                      style: TextStyle(fontSize: 12, color: p.inkSecondary),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Độ nét hình ảnh',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '${_customQuality.round()}%',
                        style: AppTheme.tabular(
                          TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: teal,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    min: 10,
                    max: 100,
                    divisions: 18,
                    value: _customQuality.clamp(10, 100),
                    label: '${_customQuality.round()}%',
                    onChanged: (v) {
                      setState(() {
                        _customQuality = v;
                        _quality = 'custom';
                      });
                    },
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Giới hạn khung hình',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '${_fps.round()} FPS',
                        style: AppTheme.tabular(
                          TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: teal,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    min: 5,
                    max: 120,
                    divisions: 23,
                    value: _fps.clamp(5, 120),
                    label: '${_fps.round()} FPS',
                    onChanged: (v) => setState(() => _fps = v),
                  ),
                  if (resolutions.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Text(
                      'Độ phân giải màn hình máy từ xa',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: resolutions.map((mode) {
                        final selected = _selectedResolution == mode;
                        return ChoiceChip(
                          label: Text(mode.label),
                          selected: selected,
                          onSelected: widget.canChangeResolution
                              ? (sel) {
                                  if (sel) {
                                    setState(() => _selectedResolution = mode);
                                  }
                                }
                              : null,
                        );
                      }).toList(),
                    ),
                    if (!widget.canChangeResolution) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Đang ở chế độ Chỉ xem — không thể đổi độ phân giải',
                        style: TextStyle(fontSize: 11.5, color: p.inkSecondary),
                      ),
                    ],
                  ],
                  const SizedBox(height: 16),
                  const Text(
                    'Giới hạn chiều rộng nén (chỉ nén giảm)',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _maxWidthOptions.map((entry) {
                      final (w, label) = entry;
                      final enabled =
                          w == 0 ||
                          effectiveNativeWidth <= 0 ||
                          w < effectiveNativeWidth;
                      return ChoiceChip(
                        label: Text(label),
                        selected: _maxWidth == w,
                        onSelected: enabled
                            ? (sel) {
                                if (sel) setState(() => _maxWidth = w);
                              }
                            : null,
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Tự động thích ứng mạng ngoài (ABR)'),
                    subtitle: const Text(
                      'Tự giảm bitrate, FPS và độ phân giải khi mạng yếu',
                    ),
                    value: _adaptiveBitrate,
                    onChanged: (v) => setState(() => _adaptiveBitrate = v),
                  ),
                  const Divider(height: 20),
                  const Text(
                    'Hiển thị cục bộ',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: _viewMode,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Kiểu hiển thị',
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
                      if (v != null) setState(() => _viewMode = v);
                    },
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Hiển thị con trỏ chuột từ xa'),
                    value: _showRemoteCursor,
                    onChanged: (v) => setState(() => _showRemoteCursor = v),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Hiển thị thông số (FPS / Ping)'),
                    value: _showQualityHud,
                    onChanged: (v) => setState(() => _showQualityHud = v),
                  ),
                ],
              ),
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
              final nextQuality = RemoteClientPrefs.normalizeQualityPreset(
                _quality,
              );
              final nextQualityVal = _customQuality.round().clamp(10, 100);
              final nextFps = _fps.round().clamp(5, 120);
              final nextCodec = RemoteClientPrefs.normalizeCodec(_codec);
              final resChanged =
                  widget.canChangeResolution &&
                  _selectedResolution != null &&
                  _selectedResolution != currentRes;

              ref
                  .read(remoteClientPrefsProvider.notifier)
                  .update(
                    qualityPreset: nextQuality,
                    customQuality: nextQualityVal,
                    customFps: nextFps,
                    adaptiveBitrate: _adaptiveBitrate,
                    maxWidth: _maxWidth,
                    preferredCodec: nextCodec,
                    viewMode: _viewMode,
                    showRemoteCursor: _showRemoteCursor,
                    showQualityHud: _showQualityHud,
                  );

              final selection = RemoteQualitySelection(
                quality: nextQuality,
                customQuality: nextQualityVal,
                fps: nextFps,
                adaptiveBitrate: _adaptiveBitrate,
                maxWidth: _maxWidth,
                codec: nextCodec,
                resolution: resChanged ? _selectedResolution : null,
              );
              widget.onApplyQuality(selection);
              if (resChanged && widget.onChangeResolution != null) {
                widget.onChangeResolution!(_selectedResolution!);
              }
              Navigator.of(context).pop();
            },
            child: const Text('Áp dụng'),
          ),
        ],
      ),
    );
  }
}

class DirectLanPasswordResult {
  const DirectLanPasswordResult({
    required this.password,
    this.savePassword = false,
    this.clearSaved = false,
  });

  final String password;
  final bool savePassword;
  final bool clearSaved;
}

class DirectLanPasswordDialog extends HookWidget {
  const DirectLanPasswordDialog({
    super.key,
    required this.target,
    this.displayName = '',
    this.errorHint,
    this.initialPassword = '',
    this.hasSavedPassword = false,
  });

  final String target;
  final String displayName;
  final String? errorHint;
  final String initialPassword;
  final bool hasSavedPassword;

  @override
  Widget build(BuildContext context) {
    final pwCtrl = useTextEditingController(text: initialPassword);
    final obscure = useState(true);
    final savePw = useState(hasSavedPassword);
    final cleared = useState(false);
    final p = context.palette;
    final label = displayName.isNotEmpty ? '$displayName ($target)' : target;

    void submit() {
      final pw = pwCtrl.text.trim();
      Navigator.of(context).pop(
        DirectLanPasswordResult(
          password: pw,
          savePassword: savePw.value && pw.isNotEmpty,
          clearSaved: cleared.value || (hasSavedPassword && !savePw.value),
        ),
      );
    }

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
              onSubmitted: (_) => submit(),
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
            const SizedBox(height: 4),
            CheckboxListTile(
              key: const Key('direct_lan_save_password_checkbox'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text(
                'Lưu mật khẩu cho máy này',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              ),
              subtitle: const Text(
                'Mã hóa AES-256 cục bộ để tự động kết nối lần sau',
                style: TextStyle(fontSize: 11.5),
              ),
              value: savePw.value,
              onChanged: (v) {
                savePw.value = v ?? false;
                if (savePw.value) cleared.value = false;
              },
            ),
            if (hasSavedPassword)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () {
                    pwCtrl.clear();
                    savePw.value = false;
                    cleared.value = true;
                  },
                  icon: const Icon(Icons.delete_outline, size: 15),
                  label: const Text(
                    'Xóa mật khẩu đã lưu',
                    style: TextStyle(fontSize: 12),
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
          onPressed: () => Navigator.of(context).pop(
            DirectLanPasswordResult(
              password: '',
              savePassword: false,
              clearSaved: cleared.value,
            ),
          ),
          child: const Text('Yêu cầu chấp nhận'),
        ),
        FilledButton(onPressed: submit, child: const Text('Kết nối')),
      ],
    );
  }
}

import 'package:material_ui/material_ui.dart';
import '../../../../core/theme/app_colors.dart';
import '../../data/models/connection_models.dart';

class RemoteQualitySelection {
  final String quality;
  final int customQuality;
  final int fps;
  final bool adaptiveBitrate;
  final int maxWidth;
  final String codec;

  const RemoteQualitySelection({
    required this.quality,
    required this.customQuality,
    required this.fps,
    required this.adaptiveBitrate,
    required this.maxWidth,
    this.codec = 'auto',
  });
}

class RemoteQualityDialog extends StatefulWidget {
  final Map<String, dynamic> options;
  final DeviceCapabilitiesModel? peerCapabilities;
  final List<String> viewerCodecs;
  final String? activeCodec;
  final bool hardwareAccelerated;
  final String? recommendedPreset;

  const RemoteQualityDialog({
    super.key,
    required this.options,
    this.peerCapabilities,
    this.viewerCodecs = const ['h264'],
    this.activeCodec,
    this.hardwareAccelerated = false,
    this.recommendedPreset,
  });

  static const labels = {
    'best': 'Sắc nét',
    'balanced': 'Cân bằng',
    'low': 'Tốc độ cao',
    'saver': 'Tiết kiệm mạng ngoài',
    'custom': 'Tùy chỉnh',
  };

  static const codecLabels = {
    'auto': 'Tự động',
    'h264': 'H.264',
    'h265': 'H.265',
    'vp9': 'VP9',
    'av1': 'AV1',
  };

  static const maxWidthLabels = <int, String>{
    0: 'Gốc',
    3840: '4K (3840px)',
    2560: '2K (2560px)',
    1920: '1080p (1920px)',
    1600: '900p (1600px)',
    1280: '720p (1280px)',
    960: '540p (960px)',
    720: 'SD (720px)',
    640: '360p (640px)',
  };

  @override
  State<RemoteQualityDialog> createState() => _RemoteQualityDialogState();
}

class _RemoteQualityDialogState extends State<RemoteQualityDialog> {
  late String _quality;
  late int _customQuality;
  late int _fps;
  late bool _adaptiveBitrate;
  late int _maxWidth;
  late String _codec;

  @override
  void initState() {
    super.initState();
    _quality = widget.options['image-quality'] as String? ?? 'balanced';
    _customQuality =
        (widget.options['custom-image-quality'] as int? ?? 75).clamp(10, 100);
    _fps = (widget.options['custom-fps'] as int? ?? 30).clamp(5, 120);
    _adaptiveBitrate = widget.options['adaptive-bitrate'] as bool? ?? true;
    _maxWidth = widget.options['max-width'] as int? ?? 0;
    _codec = widget.options['video-codec'] as String? ?? 'auto';
  }

  bool _isCodecAvailable(String codec) {
    if (codec == 'auto' || codec == 'h264') return true;
    final hostSupported = widget.peerCapabilities?.supportedCodecs ?? const [];
    final viewerOk = widget.viewerCodecs.contains(codec);
    return hostSupported.contains(codec) && viewerOk;
  }

  String _hardwareSummary() {
    final parts = <String>[];
    final active = (widget.activeCodec ?? 'h264').toUpperCase();
    parts.add('Đang dùng $active (${widget.hardwareAccelerated ? 'HW' : 'SW'})');
    final spec = widget.peerCapabilities?.summaryLabel ?? '';
    if (spec.isNotEmpty) parts.add(spec);
    final rec = widget.recommendedPreset;
    if (rec != null && RemoteQualityDialog.labels.containsKey(rec)) {
      parts.add('Đề xuất ${RemoteQualityDialog.labels[rec]}');
    }
    return parts.join(' · ');
  }

  void _applyPreset(String preset) {
    setState(() {
      _quality = preset;
      switch (preset) {
        case 'best':
          _fps = 60;
          _maxWidth = 0;
          break;
        case 'balanced':
          _fps = 30;
          _maxWidth = 0;
          break;
        case 'low':
          _fps = 15;
          _maxWidth = 1280;
          break;
        case 'saver':
          _fps = 15;
          _maxWidth = 960;
          _adaptiveBitrate = true;
          break;
        case 'custom':
          break;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return AlertDialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.border),
      ),
      title: const Text('Chất lượng truyền hình'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Chọn chế độ ưu tiên độ nét hoặc độ mượt theo mạng nội bộ và mạng ngoài',
                style: TextStyle(color: colors.textSecondary, fontSize: 13),
              ),
              if (widget.peerCapabilities != null ||
                  widget.activeCodec != null) ...[
                const SizedBox(height: 8),
                Text(
                  _hardwareSummary(),
                  style: TextStyle(
                    color: colors.textMuted,
                    fontSize: 12,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in RemoteQualityDialog.labels.entries)
                    ChoiceChip(
                      label: Text(entry.value),
                      selected: _quality == entry.key,
                      onSelected: (_) => _applyPreset(entry.key),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Bộ mã hóa video',
                style: TextStyle(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in RemoteQualityDialog.codecLabels.entries)
                    ChoiceChip(
                      key: Key('codec-chip-${entry.key}'),
                      label: Text(entry.value),
                      selected: _codec == entry.key,
                      onSelected: _isCodecAvailable(entry.key)
                          ? (_) => setState(() => _codec = entry.key)
                          : null,
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Tự động chọn AV1 hoặc H.265 khi cả máy trạm và trình duyệt đều hỗ trợ phần cứng',
                style: TextStyle(color: colors.textMuted, fontSize: 12),
              ),
              const SizedBox(height: 20),
              Text(
                'Độ nét hình ảnh · $_customQuality%',
                style: TextStyle(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Slider(
                key: const Key('custom-quality-slider'),
                value: _customQuality.toDouble(),
                min: 10,
                max: 100,
                divisions: 90,
                label: '$_customQuality%',
                semanticFormatterCallback: (value) => '${value.round()}%',
                onChanged: (value) => setState(() {
                  _quality = 'custom';
                  _customQuality = value.round();
                }),
              ),
              Text(
                _quality == 'custom'
                    ? 'Độ nét cao hơn tiêu tốn nhiều băng thông hơn'
                    : 'Kéo thanh độ nét để chuyển sang Tùy chỉnh',
                style: TextStyle(color: colors.textSecondary, fontSize: 12),
              ),
              const SizedBox(height: 20),
              Text(
                'Giới hạn khung hình · $_fps FPS',
                style: TextStyle(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Slider(
                key: const Key('custom-fps-slider'),
                value: _fps.toDouble(),
                min: 5,
                max: 120,
                divisions: 115,
                label: '$_fps FPS',
                semanticFormatterCallback: (value) => '${value.round()} FPS',
                onChanged: (value) => setState(() => _fps = value.round()),
              ),
              const SizedBox(height: 16),
              Text(
                'Giới hạn chiều rộng nén',
                style: TextStyle(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in RemoteQualityDialog.maxWidthLabels.entries)
                    ChoiceChip(
                      key: Key('remote-max-width-${entry.key}'),
                      label: Text(entry.value),
                      labelStyle: const TextStyle(
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                      selected: _maxWidth == entry.key,
                      onSelected: (_) => setState(() => _maxWidth = entry.key),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              SwitchListTile(
                key: const Key('adaptive-bitrate-switch'),
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Tự động thích ứng mạng ngoài (ABR)',
                  style: TextStyle(color: colors.textPrimary, fontSize: 14),
                ),
                subtitle: Text(
                  'Giảm bitrate, FPS và độ phân giải khi RTT cao hoặc hàng đợi đầy',
                  style: TextStyle(color: colors.textSecondary, fontSize: 12),
                ),
                value: _adaptiveBitrate,
                onChanged: (v) => setState(() => _adaptiveBitrate = v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            RemoteQualitySelection(
              quality: _quality,
              customQuality: _customQuality,
              fps: _fps,
              adaptiveBitrate: _adaptiveBitrate,
              maxWidth: _maxWidth,
              codec: _codec,
            ),
          ),
          child: const Text('Áp dụng'),
        ),
      ],
    );
  }
}

import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/network/dio_client.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_toast.dart';

class WallpaperSettingsCard extends StatefulWidget {
  const WallpaperSettingsCard({super.key});

  @override
  State<WallpaperSettingsCard> createState() => _WallpaperSettingsCardState();
}

class _WallpaperSettingsCardState extends State<WallpaperSettingsCard> {
  bool _isLoading = true;
  bool _isSaving = false;
  bool _isUploading = false;

  Uint8List? _imageBytes;
  String _imageUrl = '/api/wallpaper/image';
  double _posX = 760.0;
  double _posY = 101.0;
  double _maxWidth = 265.0;
  double _fontSize = 32.0;
  String _textColor = '#296AC4';
  int _imageWidth = 1672;
  int _imageHeight = 941;
  String _sampleText = 'KHOA-CAPCUU-01 (10.0.2.251)';

  final TextEditingController _posXCtrl = TextEditingController();
  final TextEditingController _posYCtrl = TextEditingController();
  final TextEditingController _maxWidthCtrl = TextEditingController();
  final TextEditingController _fontSizeCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    _posXCtrl.dispose();
    _posYCtrl.dispose();
    _maxWidthCtrl.dispose();
    _fontSizeCtrl.dispose();
    super.dispose();
  }

  void _syncControllers() {
    _posXCtrl.text = _posX.toStringAsFixed(0);
    _posYCtrl.text = _posY.toStringAsFixed(0);
    _maxWidthCtrl.text = _maxWidth.toStringAsFixed(0);
    _fontSizeCtrl.text = _fontSize.toStringAsFixed(0);
  }

  Future<void> _loadSettings() async {
    setState(() {
      _isLoading = true;
      _imageBytes = null;
    });
    try {
      final client = getIt<DioClient>();
      final resp = await client.dio.get('/admin/settings/wallpaper');
      final data = resp.data as Map<String, dynamic>;
      final inner = (data['data'] as Map<String, dynamic>?) ?? data;

      if (!mounted) return;
      setState(() {
        final imagePath =
            (inner['image_url'] ?? '/api/wallpaper/image').toString();
        final base = client.dio.options.baseUrl;
        final uri =
            (base.isEmpty ? Uri.base : Uri.parse(base)).resolve(imagePath);
        _imageUrl = uri.replace(queryParameters: {
          ...uri.queryParameters,
          'v': DateTime.now().microsecondsSinceEpoch.toString(),
        }).toString();
        _posX = ((inner['pos_x'] as num?) ?? 760.0).toDouble();
        _posY = ((inner['pos_y'] as num?) ?? 101.0).toDouble();
        _maxWidth = ((inner['max_width'] as num?) ?? 265.0).toDouble();
        _fontSize = ((inner['font_size'] as num?) ?? 32.0).toDouble();
        _textColor = (inner['text_color'] ?? '#296AC4').toString();
        _imageWidth = ((inner['image_width'] as num?) ?? 1672).toInt();
        _imageHeight = ((inner['image_height'] as num?) ?? 941).toInt();
        _syncControllers();
      });
      final image = await client.dio.get<List<int>>(
        _imageUrl,
        options: Options(responseType: ResponseType.bytes),
      );
      if (mounted) {
        setState(() {
          _imageBytes = Uint8List.fromList(image.data!);
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _syncControllers();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _saveSettings() async {
    setState(() => _isSaving = true);
    try {
      final client = getIt<DioClient>();
      await client.dio.post(
        '/admin/settings/wallpaper',
        data: {
          'pos_x': _posX,
          'pos_y': _posY,
          'max_width': _maxWidth,
          'font_size': _fontSize,
          'text_color': _textColor,
        },
      );
      if (mounted) {
        AppToast.success(context,
            title: 'Đã lưu cấu hình hình nền thành công');
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, title: 'Lưu cấu hình thất bại: $e');
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _resetToDefaults() async {
    setState(() => _isSaving = true);
    try {
      final client = getIt<DioClient>();
      await client.dio.post('/admin/settings/wallpaper/reset');
      await _loadSettings();
      if (mounted) {
        AppToast.success(context,
            title: 'Đã khôi phục hình nền mặc định BVĐK Khánh Hòa');
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, title: 'Khôi phục thất bại: $e');
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _pickAndUploadImage() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png'],
      );

      if (result.isEmpty) return;
      final file = result.first;
      final bytes = await file.readAsBytes();

      setState(() => _isUploading = true);
      final client = getIt<DioClient>();

      final formData = FormData.fromMap({
        'file': MultipartFile.fromBytes(bytes, filename: file.name),
        'pos_x': _posX,
        'pos_y': _posY,
        'max_width': _maxWidth,
        'font_size': _fontSize,
        'text_color': _textColor,
      });

      await client.dio.post('/admin/settings/wallpaper', data: formData);
      await _loadSettings();
      if (mounted) {
        AppToast.success(context, title: 'Tải lên hình nền mới thành công');
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, title: 'Tải lên ảnh thất bại: $e');
      }
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  void _openPositionerDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _WallpaperPositionerDialog(
        initialPosX: _posX,
        initialPosY: _posY,
        initialMaxWidth: _maxWidth,
        initialFontSize: _fontSize,
        initialTextColor: _textColor,
        imageWidth: _imageWidth,
        imageHeight: _imageHeight,
        sampleText: _sampleText,
        imageBytes: _imageBytes,
        onApply: (posX, posY, maxWidth, fontSize, textColor, sampleText) {
          setState(() {
            _posX = posX;
            _posY = posY;
            _maxWidth = maxWidth;
            _fontSize = fontSize;
            _textColor = textColor;
            _sampleText = sampleText;
            _syncControllers();
          });
          _saveSettings();
        },
      ),
    );
  }

  Color _parseColor(String hex) {
    try {
      final h = hex.replaceAll('#', '');
      return Color(int.parse('FF$h', radix: 16));
    } catch (_) {
      return const Color(0xFF296AC4);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      padding: EdgeInsets.all(context.isCompact ? 16 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.wallpaper_rounded,
                  color: colors.textSecondary, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Hình nền Máy trạm & Định vị Tọa độ Tên máy (Hospital Wallpaper)',
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Tự động đồng bộ hình nền khi dịch vụ khởi động, khắc tên máy trạm và IP chính theo tọa độ',
                      style:
                          TextStyle(color: colors.textSecondary, fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (_isSaving || _isUploading)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 20),
          Divider(color: colors.border, height: 1),
          const SizedBox(height: 20),
          if (_isLoading)
            Center(
                child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: CircularProgressIndicator(color: colors.primary),
            ))
          else ...[
            // Quick Status & Preview Row
            Wrap(
              spacing: 20,
              runSpacing: 16,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                // Info badges
                _buildInfoBadge(colors, Icons.place_rounded,
                    'Tọa độ: (${_posX.toStringAsFixed(0)}, ${_posY.toStringAsFixed(0)}) px'),
                _buildInfoBadge(
                    colors,
                    Icons.straighten_rounded,
                    _maxWidth == 0
                        ? 'Chiều rộng: Tự động theo tên'
                        : 'Khung tối đa: ${_maxWidth.toStringAsFixed(0)} px'),
                _buildInfoBadge(colors, Icons.format_size_rounded,
                    'Cỡ chữ: ${_fontSize.toStringAsFixed(0)} px'),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: _parseColor(_textColor),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 1.5),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _textColor,
                      style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 20),

            // Action Buttons
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                ElevatedButton.icon(
                  icon: const Icon(Icons.crop_free_rounded, size: 18),
                  label: const Text('Công cụ Định vị Tọa độ Trực quan'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colors.primary,
                    foregroundColor: colors.primaryButtonText,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 18, vertical: 12),
                  ),
                  onPressed: _openPositionerDialog,
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.upload_file_rounded, size: 18),
                  label: const Text('Tải ảnh nền mới'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.textPrimary,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                  ),
                  onPressed: _pickAndUploadImage,
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.restore_rounded, size: 18),
                  label: const Text('Khôi phục mặc định BVĐKKH'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.danger,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                  ),
                  onPressed: _resetToDefaults,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildInfoBadge(AppColorPalette colors, IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: colors.surfaceDark.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: colors.primary),
          const SizedBox(width: 6),
          Flexible(
              child: Text(text,
                  style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600))),
        ],
      ),
    );
  }
}

class _WallpaperPositionerDialog extends StatefulWidget {
  final double initialPosX;
  final double initialPosY;
  final double initialMaxWidth;
  final double initialFontSize;
  final String initialTextColor;
  final int imageWidth;
  final int imageHeight;
  final String sampleText;
  final Uint8List? imageBytes;
  final Function(double posX, double posY, double maxWidth, double fontSize,
      String textColor, String sampleText) onApply;

  const _WallpaperPositionerDialog({
    required this.initialPosX,
    required this.initialPosY,
    required this.initialMaxWidth,
    required this.initialFontSize,
    required this.initialTextColor,
    required this.imageWidth,
    required this.imageHeight,
    required this.sampleText,
    required this.imageBytes,
    required this.onApply,
  });

  @override
  State<_WallpaperPositionerDialog> createState() =>
      _WallpaperPositionerDialogState();
}

class _WallpaperPositionerDialogState
    extends State<_WallpaperPositionerDialog> {
  late double _posX;
  late double _posY;
  late double _maxWidth;
  late double _fontSize;
  late bool _autoWidth;
  late String _textColor;
  late TextEditingController _sampleCtrl;

  final List<String> _presetColors = [
    '#296AC4',
    '#1E293B',
    '#DC2626',
    '#059669',
    '#D97706',
    '#FFFFFF',
  ];

  @override
  void initState() {
    super.initState();
    _posX = widget.initialPosX;
    _posY = widget.initialPosY;
    _autoWidth = widget.initialMaxWidth == 0;
    _maxWidth = _autoWidth ? 265 : widget.initialMaxWidth;
    _fontSize = widget.initialFontSize;
    _textColor = widget.initialTextColor;
    _sampleCtrl = TextEditingController(text: widget.sampleText);
  }

  @override
  void dispose() {
    _sampleCtrl.dispose();
    super.dispose();
  }

  Color _parseColor(String hex) {
    try {
      final h = hex.replaceAll('#', '');
      return Color(int.parse('FF$h', radix: 16));
    } catch (_) {
      return const Color(0xFF296AC4);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final size = MediaQuery.sizeOf(context);
    final compact = context.isCompact;
    final dialogWidth = size.width > 1200 ? 1100.0 : (size.width * 0.95);
    final dialogHeight = size.height > 900 ? 820.0 : (size.height * 0.92);

    final body = Flex(
      direction: compact ? Axis.vertical : Axis.horizontal,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
      children: [
        // Left Canvas Area
        Expanded(
          flex: compact ? 0 : 7,
          child: SizedBox(
            height: compact ? 180 : null,
            child: Container(
              color: Colors.black.withValues(alpha: 0.15),
              padding: const EdgeInsets.all(16),
              child: Center(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final origW = widget.imageWidth.toDouble();
                    final origH = widget.imageHeight.toDouble();
                    final aspect = origW / origH;

                    double canvasW = constraints.maxWidth;
                    double canvasH = canvasW / aspect;
                    if (canvasH > constraints.maxHeight) {
                      canvasH = constraints.maxHeight;
                      canvasW = canvasH * aspect;
                    }

                    final scale = canvasW / origW;
                    final scaledX = _posX * scale;
                    final scaledY = _posY * scale;
                    final painter = TextPainter(
                      text: TextSpan(
                          text: _sampleCtrl.text.isEmpty
                              ? 'TEN-MAY-TINH'
                              : _sampleCtrl.text,
                          style: TextStyle(
                              fontSize: _fontSize,
                              fontWeight: FontWeight.bold)),
                      textDirection: TextDirection.ltr,
                    )..layout();
                    final width =
                        (_autoWidth ? painter.width + 12 / scale : _maxWidth)
                            .clamp(1.0, origW);
                    painter.dispose();
                    final scaledWidth = width * scale;
                    final scaledFontSize = _fontSize * scale;

                    return GestureDetector(
                      onTapDown: (details) {
                        setState(() {
                          _posX = (details.localPosition.dx / scale)
                              .clamp(0.0, origW - width);
                          _posY = (details.localPosition.dy / scale)
                              .clamp(0.0, origH);
                        });
                      },
                      child: Stack(
                        children: [
                          // Base Wallpaper Image
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.memory(
                              widget.imageBytes ?? Uint8List(0),
                              width: canvasW,
                              height: canvasH,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => Container(
                                width: canvasW,
                                height: canvasH,
                                color: const Color(0xFF1E293B),
                                child: Center(
                                  child: Text(
                                    'Không tải được hình nền từ máy chủ\n(${widget.imageWidth} x ${widget.imageHeight})',
                                    textAlign: TextAlign.center,
                                    style:
                                        TextStyle(color: colors.textSecondary),
                                  ),
                                ),
                              ),
                            ),
                          ),

                          // Draggable Bounding Box
                          Positioned(
                            left: scaledX.clamp(0.0, canvasW - scaledWidth),
                            top: (scaledY - (scaledFontSize * 1.5))
                                .clamp(0.0, canvasH - 30.0),
                            width: scaledWidth,
                            child: GestureDetector(
                              onPanUpdate: (details) {
                                setState(() {
                                  _posX = (_posX + (details.delta.dx / scale))
                                      .clamp(0.0, origW - width);
                                  _posY = (_posY + (details.delta.dy / scale))
                                      .clamp(0.0, origH);
                                });
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 4, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.85),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(
                                    color: colors.primary,
                                    width: 1.5,
                                  ),
                                ),
                                child: Text(
                                  _sampleCtrl.text.isNotEmpty
                                      ? _sampleCtrl.text
                                      : 'TEN-MAY-TINH',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: _parseColor(_textColor),
                                    fontSize: scaledFontSize,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),

        // Right Controls Panel
        Flexible(
          flex: 0,
          child: Container(
            width: compact ? double.infinity : 320,
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: colors.border)),
              color: colors.surface,
            ),
            padding: const EdgeInsets.all(20),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Thông số Vị trí & Phông chữ',
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Sample Text Field
                  Text('Tên máy & IP xem trước:',
                      style:
                          TextStyle(color: colors.textSecondary, fontSize: 12)),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _sampleCtrl,
                    style: TextStyle(color: colors.textPrimary),
                    decoration: const InputDecoration(
                      hintText: 'Nhập tên máy (IP) thử nghiệm',
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 16),

                  // Pos X
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text('Tọa độ X:',
                          style: TextStyle(
                              color: colors.textSecondary, fontSize: 12)),
                      Text('${_posX.toStringAsFixed(0)} px',
                          style: TextStyle(
                              color: colors.primary,
                              fontWeight: FontWeight.w500)),
                    ],
                  ),
                  Slider(
                    value: _posX.clamp(0.0, widget.imageWidth.toDouble()),
                    min: 0,
                    max: widget.imageWidth.toDouble(),
                    onChanged: (v) => setState(() => _posX = v),
                  ),

                  // Pos Y
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text('Tọa độ Y:',
                          style: TextStyle(
                              color: colors.textSecondary, fontSize: 12)),
                      Text('${_posY.toStringAsFixed(0)} px',
                          style: TextStyle(
                              color: colors.primary,
                              fontWeight: FontWeight.w500)),
                    ],
                  ),
                  Slider(
                    value: _posY.clamp(0.0, widget.imageHeight.toDouble()),
                    min: 0,
                    max: widget.imageHeight.toDouble(),
                    onChanged: (v) => setState(() => _posY = v),
                  ),

                  Row(children: [
                    const Expanded(
                        child: Text('Chiều rộng tự động theo tên',
                            style: TextStyle(fontSize: 12))),
                    Switch(
                        value: _autoWidth,
                        onChanged: (value) =>
                            setState(() => _autoWidth = value)),
                  ]),
                  // Max Width
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text('Chiều rộng:',
                          style: TextStyle(
                              color: colors.textSecondary, fontSize: 12)),
                      Text(
                          _autoWidth
                              ? 'Tự động'
                              : '${_maxWidth.toStringAsFixed(0)} px',
                          style: TextStyle(
                              color: colors.primary,
                              fontWeight: FontWeight.w500)),
                    ],
                  ),
                  Slider(
                    value: _maxWidth.clamp(50.0, 800.0),
                    min: 50,
                    max: 800,
                    onChanged: _autoWidth
                        ? null
                        : (v) => setState(() => _maxWidth = v),
                  ),

                  // Font Size
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text('Cỡ chữ gốc:',
                          style: TextStyle(
                              color: colors.textSecondary, fontSize: 12)),
                      Text('${_fontSize.toStringAsFixed(0)} px',
                          style: TextStyle(
                              color: colors.primary,
                              fontWeight: FontWeight.w500)),
                    ],
                  ),
                  Slider(
                    value: _fontSize.clamp(12.0, 64.0),
                    min: 12,
                    max: 64,
                    onChanged: (v) => setState(() => _fontSize = v),
                  ),
                  const SizedBox(height: 12),

                  // Color Palette
                  Text('Màu chữ thương hiệu:',
                      style:
                          TextStyle(color: colors.textSecondary, fontSize: 12)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: _presetColors.map((hex) {
                      final isSel = _textColor.toUpperCase() == hex;
                      return InkWell(
                        onTap: () => setState(() => _textColor = hex),
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: _parseColor(hex),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color:
                                  isSel ? colors.primary : colors.border,
                              width: isSel ? 2.5 : 1,
                            ),
                          ),
                          child: isSel
                              ? Icon(
                                  Icons.check,
                                  size: 16,
                                  color: hex == '#FFFFFF'
                                      ? Colors.black
                                      : Colors.white,
                                )
                              : null,
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );

    return Dialog(
      backgroundColor: colors.surface,
      insetPadding: EdgeInsets.all(compact ? 8 : 16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.border),
      ),
      child: SizedBox(
        width: dialogWidth,
        height: dialogHeight,
        child: Column(
          children: [
            // Dialog Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: colors.border)),
              ),
              child: Row(
                children: [
                  Icon(Icons.crop_free_rounded,
                      color: colors.primary, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text(
                    compact
                        ? 'Định vị tên máy trên hình nền'
                        : 'Công cụ Định vị Tọa độ Khắc tên Máy tính trên Hình nền',
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  )),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    tooltip: 'Đóng',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // Dialog Body: Canvas on Left/Top, Sliders on Right/Bottom
            Expanded(
              child: compact ? SingleChildScrollView(child: body) : body,
            ),

            // Dialog Footer
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: colors.border)),
              ),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 12,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Hủy bỏ'),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: colors.primaryButtonText,
                    ),
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onApply(
                        _posX,
                        _posY,
                        _autoWidth ? 0 : _maxWidth,
                        _fontSize,
                        _textColor,
                        _sampleCtrl.text,
                      );
                    },
                    child: const Text('Lưu & Áp dụng Toàn viện'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

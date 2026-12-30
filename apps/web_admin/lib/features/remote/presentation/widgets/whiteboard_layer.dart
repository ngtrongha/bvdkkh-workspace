import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/theme/app_colors.dart';
import '../bloc/remote_session_bloc.dart';
import '../bloc/remote_session_event.dart';

class DrawnLine {
  final List<Offset> path;
  final Color color;
  final double width;

  DrawnLine({required this.path, required this.color, required this.width});
}

class WhiteboardLayer extends StatefulWidget {
  final Widget child;
  final void Function(DrawnLine line)? onStrokeCompleted;

  const WhiteboardLayer({
    super.key,
    required this.child,
    this.onStrokeCompleted,
  });

  @override
  State<WhiteboardLayer> createState() => _WhiteboardLayerState();
}

class _WhiteboardLayerState extends State<WhiteboardLayer> {
  final List<DrawnLine> _lines = [];
  DrawnLine? _currentLine;

  Color _selectedColor = const Color(0xFFEF4444); // Red default
  double _selectedWidth = 4.0;
  bool _isEraser = false;

  final List<Color> _palette = [
    const Color(0xFFEF4444), // Red
    const Color(0xFFF59E0B), // Yellow/Amber
    const Color(0xFF10B981), // Green
    const Color(0xFF38BDF8), // Light Blue
    const Color(0xFFA855F7), // Purple
    Colors.white,
  ];

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return Stack(
      children: [
        widget.child,

        // Drawing Canvas
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (details) {
              setState(() {
                final point = details.localPosition;
                _currentLine = DrawnLine(
                  path: [point],
                  color: _isEraser ? Colors.transparent : _selectedColor,
                  width: _selectedWidth,
                );
              });
            },
            onPanUpdate: (details) {
              setState(() {
                if (_currentLine != null) {
                  _currentLine!.path.add(details.localPosition);
                }
              });
            },
            onPanEnd: (details) {
              DrawnLine? completed;
              setState(() {
                if (_currentLine != null && _currentLine!.path.isNotEmpty) {
                  completed = _currentLine;
                  _lines.add(_currentLine!);
                  _currentLine = null;
                }
              });
              if (completed != null) {
                widget.onStrokeCompleted?.call(completed!);
              }
            },
            child: CustomPaint(
              painter:
                  _WhiteboardPainter(lines: _lines, currentLine: _currentLine),
              size: Size.infinite,
            ),
          ),
        ),

        // Floating Whiteboard Controls Toolbar
        Positioned(
          top: 16,
          left: 12,
          right: 12,
          child: Center(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: colors.surface.withValues(alpha: 0.95),
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(color: colors.border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.25),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.draw_rounded, color: colors.primary, size: 18),
                    const SizedBox(width: 8),
                    Text(
                      'Bút vẽ (Whiteboard)',
                      style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(width: 14),

                    // Color Palette
                    for (final color in _palette)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: GestureDetector(
                          onTap: () {
                            setState(() {
                              _selectedColor = color;
                              _isEraser = false;
                            });
                          },
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: (_selectedColor == color && !_isEraser)
                                    ? colors.primary
                                    : Colors.black26,
                                width: (_selectedColor == color && !_isEraser)
                                    ? 2.5
                                    : 1,
                              ),
                            ),
                          ),
                        ),
                      ),

                    const SizedBox(width: 12),
                    Container(width: 1, height: 20, color: colors.border),
                    const SizedBox(width: 8),

                    // Stroke Width Toggle (Thin, Medium, Thick)
                    PopupMenuButton<double>(
                      tooltip: 'Độ dày nét vẽ',
                      initialValue: _selectedWidth,
                      icon: Icon(Icons.line_weight_rounded,
                          size: 18, color: colors.textSecondary),
                      onSelected: (w) => setState(() => _selectedWidth = w),
                      color: colors.surface,
                      itemBuilder: (ctx) => [
                        PopupMenuItem(
                            value: 2.0,
                            child: Text('Nét mảnh (2px)',
                                style: TextStyle(color: colors.textPrimary))),
                        PopupMenuItem(
                            value: 4.0,
                            child: Text('Nét vừa (4px)',
                                style: TextStyle(color: colors.textPrimary))),
                        PopupMenuItem(
                            value: 8.0,
                            child: Text('Nét đậm (8px)',
                                style: TextStyle(color: colors.textPrimary))),
                      ],
                    ),

                    // Undo Button
                    IconButton(
                      icon: Icon(Icons.undo_rounded,
                          size: 18, color: colors.textSecondary),
                      tooltip: 'Hoàn tác (Undo)',
                      onPressed: _lines.isNotEmpty
                          ? () => setState(() => _lines.removeLast())
                          : null,
                    ),

                    // Clear All Button
                    IconButton(
                      icon: const Icon(Icons.delete_sweep_rounded,
                          size: 18, color: Color(0xFFEF4444)),
                      tooltip: 'Xóa toàn bộ hình vẽ',
                      onPressed: _lines.isNotEmpty
                          ? () => setState(() => _lines.clear())
                          : null,
                    ),

                    const SizedBox(width: 6),
                    Container(width: 1, height: 20, color: colors.border),
                    const SizedBox(width: 6),

                    // Close Whiteboard Button
                    IconButton(
                      icon: Icon(Icons.close_rounded,
                          size: 18, color: colors.textSecondary),
                      tooltip: 'Tắt chế độ vẽ',
                      onPressed: () => context
                          .read<RemoteSessionBloc>()
                          .add(const RemoteSessionToggleWhiteboard(false)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _WhiteboardPainter extends CustomPainter {
  final List<DrawnLine> lines;
  final DrawnLine? currentLine;

  _WhiteboardPainter({required this.lines, this.currentLine});

  @override
  void paint(Canvas canvas, Size size) {
    for (final line in lines) {
      _drawLine(canvas, line);
    }
    if (currentLine != null) {
      _drawLine(canvas, currentLine!);
    }
  }

  void _drawLine(Canvas canvas, DrawnLine line) {
    if (line.path.length < 2) {
      if (line.path.length == 1) {
        final paint = Paint()
          ..color = line.color
          ..strokeCap = StrokeCap.round
          ..strokeWidth = line.width;
        canvas.drawCircle(line.path.first, line.width / 2, paint);
      }
      return;
    }

    final paint = Paint()
      ..color = line.color
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = line.width
      ..style = PaintingStyle.stroke;

    final path = Path();
    path.moveTo(line.path.first.dx, line.path.first.dy);
    for (int i = 1; i < line.path.length; i++) {
      path.lineTo(line.path[i].dx, line.path[i].dy);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _WhiteboardPainter oldDelegate) => true;
}

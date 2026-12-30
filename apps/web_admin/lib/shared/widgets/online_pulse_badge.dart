import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_colors.dart';

/// Calm flat connection status indicator dot (no glow or infinite pulse).
class OnlinePulseBadge extends StatelessWidget {
  final bool isOnline;
  final double size;

  const OnlinePulseBadge({
    super.key,
    required this.isOnline,
    this.size = 8,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: isOnline
            ? colors.success
            : colors.textMuted.withValues(alpha: 0.45),
        shape: BoxShape.circle,
      ),
    );
  }
}

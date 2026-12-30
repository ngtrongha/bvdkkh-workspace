import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_colors.dart';

/// Monochrome operating-system icon aligned to a fixed square box.
class OsIcon extends StatelessWidget {
  final String os;
  final double size;

  const OsIcon({
    super.key,
    required this.os,
    this.size = 16,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final lower = os.toLowerCase();
    IconData iconData = Icons.devices_other_rounded;

    if (lower.contains('win')) {
      iconData = Icons.window_rounded;
    } else if (lower.contains('mac') ||
        lower.contains('darwin') ||
        lower.contains('ios') ||
        lower.contains('apple')) {
      iconData = Icons.apple_rounded;
    } else if (lower.contains('linux') ||
        lower.contains('ubuntu') ||
        lower.contains('debian') ||
        lower.contains('centos')) {
      iconData = Icons.terminal_rounded;
    } else if (lower.contains('android')) {
      iconData = Icons.android_rounded;
    }

    return SizedBox(
      width: size,
      height: size,
      child: Center(
        child: Icon(iconData, color: colors.textSecondary, size: size),
      ),
    );
  }
}

/// Utility for formatting and cleaning raw OS telemetry strings
/// into clean, human-readable operating system names.
String formatOs(String? rawOs, {String fallback = '—'}) {
  if (rawOs == null || rawOs.trim().isEmpty) return fallback;

  String formatted = rawOs.trim();

  // 1. Remove leading platform slash prefix (e.g. "windows / Windows 10 Pro - 10 (19045.3803)" or "windows/Windows 7")
  if (formatted.contains('/')) {
    final parts = formatted.split('/');
    if (parts.length > 1 && parts[1].trim().isNotEmpty) {
      formatted = parts.sublist(1).join('/').trim();
    } else {
      formatted = parts[0].trim();
    }
  }

  // 2. Strip redundant build suffix like " - 10 (19045.3803)" or " - 11 (26200)" or " - 0 (7601.24544)" or " - 0 (7601)"
  final buildRegex = RegExp(r'\s*-\s*\d+(\s*\(\d+[^)]*\))?$');
  formatted = formatted.replaceAll(buildRegex, '').trim();

  // 3. Normalize single word lowercase platforms
  final lower = formatted.toLowerCase();
  if (lower == 'windows') return 'Windows';
  if (lower == 'linux') return 'Linux';
  if (lower == 'darwin' || lower == 'macos') return 'macOS';
  if (lower == 'android') return 'Android';
  if (lower == 'ios') return 'iOS';

  return formatted.isNotEmpty ? formatted : fallback;
}

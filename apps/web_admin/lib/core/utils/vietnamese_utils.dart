/// Utility functions for Vietnamese text processing and accent-insensitive search.
class VietnameseUtils {
  VietnameseUtils._();

  static const _vietnameseMap = {
    'a': 'aàáảãạăằắẳẵặâầấẩẫậ',
    'A': 'AÀÁẢÃẠĂẰẮẲẴẶÂẦẤẨẪẬ',
    'd': 'dđ',
    'D': 'DĐ',
    'e': 'eèéẻẽẹêềếểễệ',
    'E': 'EÈÉẺẼẸÊỀẾỂỄỆ',
    'i': 'iìíỉĩị',
    'I': 'IÌÍỈĨỊ',
    'o': 'oòóỏõọôồốổỗộơờớởỡợ',
    'O': 'OÒÓỎÕỌÔỒỐỔỖỘƠỜỚỞỠỢ',
    'u': 'uùúủũụưừứửữự',
    'U': 'UÙÚỦŨỤƯỪỨỬỮỰ',
    'y': 'yỳýỷỹỵ',
    'Y': 'YỲÝỶỸỴ',
  };

  static final Map<int, String> _charMap = () {
    final map = <int, String>{};
    for (final entry in _vietnameseMap.entries) {
      final replacement = entry.key;
      for (final rune in entry.value.runes) {
        map[rune] = replacement;
      }
    }
    return map;
  }();

  /// Converts a Vietnamese string to unaccented (không dấu) format.
  /// Handles both precomposed characters (NFC) and combining diacritical marks (NFD).
  static String toUnaccent(String input) {
    if (input.isEmpty) return input;

    final buffer = StringBuffer();
    for (final rune in input.runes) {
      // Ignore combining diacritical marks (U+0300 to U+036F)
      if (rune >= 0x0300 && rune <= 0x036F) {
        continue;
      }
      final replaced = _charMap[rune];
      if (replaced != null) {
        buffer.write(replaced);
      } else {
        buffer.writeCharCode(rune);
      }
    }
    return buffer.toString().toLowerCase();
  }

  /// Checks if [source] matches [query] using case-insensitive and diacritic-insensitive comparison.
  /// Returns true if [query] is empty or if [source] contains [query] (with or without accents).
  static bool match(String? source, String? query) {
    if (query == null || query.trim().isEmpty) return true;
    if (source == null || source.isEmpty) return false;

    final trimmedQuery = query.trim().toLowerCase();
    final lowerSource = source.toLowerCase();

    // Fast check: direct substring match (e.g. searching with accents or exact match)
    if (lowerSource.contains(trimmedQuery)) return true;

    // Unaccented match (e.g. searching without accents)
    final unaccentSource = toUnaccent(lowerSource);
    final unaccentQuery = toUnaccent(trimmedQuery);

    return unaccentSource.contains(unaccentQuery);
  }

  /// Checks if any string in [sources] matches [query].
  static bool matchesAny(Iterable<String?> sources, String? query) {
    if (query == null || query.trim().isEmpty) return true;
    for (final source in sources) {
      if (match(source, query)) return true;
    }
    return false;
  }
}

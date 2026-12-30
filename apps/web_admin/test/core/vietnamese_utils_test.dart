import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/core/utils/vietnamese_utils.dart';

void main() {
  group('VietnameseUtils Tests', () {
    test('toUnaccent converts all accented Vietnamese characters to ASCII', () {
      expect(
        VietnameseUtils.toUnaccent('Bệnh viện Đa khoa Tỉnh'),
        'benh vien da khoa tinh',
      );
      expect(
        VietnameseUtils.toUnaccent('Khoa Cấp Cứu & Hồi Sức Tích Cực'),
        'khoa cap cuu & hoi suc tich cuc',
      );
      expect(
        VietnameseUtils.toUnaccent('ĐỖ VĂN NGHĨA - Bác sĩ'),
        'do van nghia - bac si',
      );
    });

    test('match matches with accents and without accents', () {
      const source = 'Khoa Khám Bệnh - Phòng Xét Nghiệm 01';

      // Exact match
      expect(VietnameseUtils.match(source, 'Khám Bệnh'), isTrue);
      // Unaccented match
      expect(VietnameseUtils.match(source, 'kham benh'), isTrue);
      expect(VietnameseUtils.match(source, 'xet nghiem'), isTrue);
      expect(VietnameseUtils.match(source, 'xet nghiem 01'), isTrue);
      expect(VietnameseUtils.match(source, 'phong'), isTrue);

      // Non-match
      expect(VietnameseUtils.match(source, 'ngoai khoa'), isFalse);
    });

    test('matchesAny checks across multiple fields', () {
      expect(
        VietnameseUtils.matchesAny(
          ['DESKTOP-ABC', 'Nguyễn Văn An', 'Khoa Nội Tổng Hợp'],
          'nguyen van an',
        ),
        isTrue,
      );
      expect(
        VietnameseUtils.matchesAny(
          ['DESKTOP-ABC', 'Nguyễn Văn An', 'Khoa Nội Tổng Hợp'],
          'noi tong hop',
        ),
        isTrue,
      );
      expect(
        VietnameseUtils.matchesAny(
          ['DESKTOP-ABC', 'Nguyễn Văn An', 'Khoa Nội Tổng Hợp'],
          'ngoai nhi',
        ),
        isFalse,
      );
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/shared/models/paginated_records.dart';

void main() {
  String parseName(Object? json) =>
      (json as Map<String, dynamic>)['name'] as String;

  group('PaginatedRecords.fromResponse', () {
    test('handles wrapped bare list (packages/jobs/wol logs) with slicing', () {
      final response = {
        'code': 200,
        'data': [
          {'name': 'pkg-1'},
          {'name': 'pkg-2'},
          {'name': 'pkg-3'},
        ],
        'message': 'ok',
      };

      final page1 = PaginatedRecords<String>.fromResponse(
        response,
        parseName,
        current: 1,
        size: 2,
      );
      expect(page1.records, ['pkg-1', 'pkg-2']);
      expect(page1.total, 3);
      expect(page1.current, 1);
      expect(page1.size, 2);

      final page2 = PaginatedRecords<String>.fromResponse(
        response,
        parseName,
        current: 2,
        size: 2,
      );
      expect(page2.records, ['pkg-3']);
      expect(page2.total, 3);
      expect(page2.current, 2);
      expect(page2.size, 2);

      final pageOutOfRange = PaginatedRecords<String>.fromResponse(
        response,
        parseName,
        current: 5,
        size: 2,
      );
      expect(pageOutOfRange.records, isEmpty);
      expect(pageOutOfRange.total, 3);
    });

    test('handles empty wrapped bare list', () {
      final empty = PaginatedRecords<String>.fromResponse(
        {'code': 200, 'data': <dynamic>[], 'message': 'ok'},
        parseName,
        current: 1,
        size: 10,
      );
      expect(empty.records, isEmpty);
      expect(empty.total, 0);
      expect(empty.current, 1);
      expect(empty.size, 10);
    });

    test('handles list/page/page_size shape (devices/sessions/file-transfer)',
        () {
      final parsed = PaginatedRecords<String>.fromResponse(
        {
          'code': 200,
          'data': {
            'list': [
              {'name': 'dev-1'},
              {'name': 'dev-2'},
            ],
            'total': 25,
            'page': 2,
            'page_size': 10,
          },
        },
        parseName,
      );
      expect(parsed.records, ['dev-1', 'dev-2']);
      expect(parsed.total, 25);
      expect(parsed.current, 2);
      expect(parsed.size, 10);
    });

    test('handles items/limit shape (audit logs)', () {
      final parsed = PaginatedRecords<String>.fromResponse(
        {
          'code': 200,
          'data': {
            'items': [
              {'name': 'evt-1'},
              {'name': 'evt-2'},
              {'name': 'evt-3'},
            ],
            'total': 3,
            'limit': 100,
          },
        },
        parseName,
      );
      expect(parsed.records, ['evt-1', 'evt-2', 'evt-3']);
      expect(parsed.total, 3);
      expect(parsed.current, 1);
      expect(parsed.size, 100);
    });

    test('handles records/current/size shape (users)', () {
      final parsed = PaginatedRecords<String>.fromResponse(
        {
          'code': 200,
          'data': {
            'records': [
              {'name': 'u-1'},
              {'name': 'u-2'},
            ],
            'total': 2,
            'current': 1,
            'size': 10,
          },
        },
        parseName,
      );
      expect(parsed.records, ['u-1', 'u-2']);
      expect(parsed.total, 2);
      expect(parsed.current, 1);
      expect(parsed.size, 10);
    });

    test('throws FormatException for invalid response type', () {
      expect(
        () => PaginatedRecords<String>.fromResponse('bad', parseName),
        throwsFormatException,
      );
    });
  });
}

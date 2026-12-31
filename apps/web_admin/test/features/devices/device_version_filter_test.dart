import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/features/devices/data/models/device_model.dart';
import 'package:bvdkkh_workspace_admin/features/devices/data/repositories/device_repository.dart';
import 'package:bvdkkh_workspace_admin/features/devices/presentation/bloc/device_bloc.dart';
import 'package:bvdkkh_workspace_admin/shared/models/paginated_records.dart';

class _RecordingAdapter implements HttpClientAdapter {
  RequestOptions? lastOptions;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastOptions = options;
    requests.add(options);
    final payload = jsonEncode({
      'code': 200,
      'data': {'list': [], 'total': 0, 'page': 1, 'page_size': 10},
      'message': 'ok',
    });
    return ResponseBody.fromString(
      payload,
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _FakeDeviceRepository extends DeviceRepository {
  final List<(String?, String?)> recordedSorts = [];

  _FakeDeviceRepository() : super(DioClient(baseUrl: 'https://test.local'));

  @override
  Future<PaginatedRecords<DeviceModel>> getDevices({
    int current = 1,
    int size = 10,
    String? hostname,
    String? deviceCode,
    String? keyword,
    String? groupGuid,
    String? status,
    String? vip,
    String? version,
    String? protocolVersion,
    String? sortBy,
    String? sortOrder,
  }) async {
    recordedSorts.add((sortBy, sortOrder));
    return const PaginatedRecords<DeviceModel>(
      records: [],
      total: 0,
      current: 1,
      size: 10,
    );
  }
}

void main() {
  group('Device Version Filter Tests', () {
    test('DeviceFetchRequested correctly retains version parameter', () {
      final event = DeviceFetchRequested(
        page: 1,
        pageSize: 20,
        version: '1.5.17',
        status: 'online',
      );

      expect(event.version, '1.5.17');
      expect(event.page, 1);
      expect(event.status, 'online');
    });

    test('DeviceLoaded retains selectedVersion and copyWith updates it', () {
      final loaded = DeviceLoaded(
        devices: const [],
        total: 0,
        currentPage: 1,
        pageSize: 10,
        selectedVersion: '1.5.17',
      );

      expect(loaded.selectedVersion, '1.5.17');

      final updated = loaded.copyWith(selectedVersion: '1.4.8');
      expect(updated.selectedVersion, '1.4.8');

      final cleared = loaded.copyWith(selectedVersion: '');
      expect(cleared.selectedVersion, '');
    });

    test('DeviceModel parses version from json properly', () {
      final json = {
        'id': 10,
        'device_code': '987654321',
        'hostname': 'PC-VIP-01',
        'username': 'doctor',
        'os': 'Windows 10 Pro',
        'memory': '32 GB',
        'cpu': 'Intel Core i9',
        'version': '1.5.17',
        'status': 1,
        'disabled': false,
        'is_online': true,
        'conns': 1,
        'ip': '172.16.3.100',
        'note': 'Khoa Ngoại',
        'group_name': 'Khoa Lâm Sàng',
        'group_guid': 'group-guid-99',
        'hardware_info': '',
        'network_info': '',
        'allow_auto_password': true,
        'created_at': '2026-10-20 10:00:00',
        'updated_at': '2026-10-20 12:00:00',
      };

      final device = DeviceModel.fromJson(json);
      expect(device.version, '1.5.17');
      expect(device.displayOs, 'Windows 10 Pro');
    });

    test('DeviceRepository omits vip=all and forwards vip=vip / vip=normal',
        () async {
      final client = DioClient(baseUrl: 'https://test.local');
      final adapter = _RecordingAdapter();
      client.dio.httpClientAdapter = adapter;
      final repo = DeviceRepository(client);

      await repo.getDevices(vip: 'all');
      expect(adapter.lastOptions?.queryParameters.containsKey('vip'), isFalse);

      await repo.getDevices(vip: 'vip');
      expect(adapter.lastOptions?.queryParameters['vip'], 'vip');

      await repo.getDevices(vip: 'normal');
      expect(adapter.lastOptions?.queryParameters['vip'], 'normal');
    });

    test('DeviceBloc clears sortBy and sortOrder when passed empty strings',
        () async {
      final repo = _FakeDeviceRepository();
      final bloc = DeviceBloc(repo);

      bloc.add(DeviceFetchRequested(sortBy: 'hostname', sortOrder: 'desc'));
      await Future<void>.delayed(Duration.zero);
      expect(repo.recordedSorts.last, ('hostname', 'desc'));

      bloc.add(DeviceFetchRequested(sortBy: '', sortOrder: ''));
      await Future<void>.delayed(Duration.zero);
      expect(repo.recordedSorts.last, (null, null));

      await bloc.close();
    });
  });
}

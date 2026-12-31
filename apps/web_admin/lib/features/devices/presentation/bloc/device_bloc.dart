import 'package:flutter_bloc/flutter_bloc.dart';
import '../../data/models/device_model.dart';
import '../../data/repositories/device_repository.dart';

abstract class DeviceEvent {}

class DeviceFetchRequested extends DeviceEvent {
  final int page;
  final int pageSize;
  final String? keyword;
  final String? groupGuid;
  final String? status;
  final String? vip;
  final String? version;
  final String? protocolVersion;
  final String? sortBy;
  final String? sortOrder;

  DeviceFetchRequested({
    this.page = 1,
    this.pageSize = 10,
    this.keyword,
    this.groupGuid,
    this.status,
    this.vip,
    this.version,
    this.protocolVersion,
    this.sortBy,
    this.sortOrder,
  });
}

class DeviceAssignGroupRequested extends DeviceEvent {
  final List<String> deviceIds;
  final String groupGuid;

  DeviceAssignGroupRequested({
    required this.deviceIds,
    required this.groupGuid,
  });
}

class DeviceDeleteRequested extends DeviceEvent {
  final List<String> deviceIds;

  DeviceDeleteRequested({required this.deviceIds});
}

class DeviceToggleStatusRequested extends DeviceEvent {
  final int id;
  final bool enable;

  DeviceToggleStatusRequested({
    required this.id,
    required this.enable,
  });
}

class DeviceAutoPasswordToggled extends DeviceEvent {
  final String deviceCode;
  final bool allowAutoPassword;

  DeviceAutoPasswordToggled({
    required this.deviceCode,
    required this.allowAutoPassword,
  });
}

class DeviceNoteUpdated extends DeviceEvent {
  final String deviceCode;
  final String note;

  DeviceNoteUpdated({
    required this.deviceCode,
    required this.note,
  });
}

class DeviceWakeOnLanRequested extends DeviceEvent {
  final String deviceCode;
  final String? customMac;
  final void Function(Map<String, dynamic> result)? onResult;

  DeviceWakeOnLanRequested({
    required this.deviceCode,
    this.customMac,
    this.onResult,
  });
}

class DeviceBulkWakeOnLanRequested extends DeviceEvent {
  final List<String> deviceIds;
  final void Function(Map<String, dynamic> result)? onResult;

  DeviceBulkWakeOnLanRequested({
    required this.deviceIds,
    this.onResult,
  });
}

abstract class DeviceState {}

class DeviceInitial extends DeviceState {}

class DeviceLoading extends DeviceState {}

class DeviceLoaded extends DeviceState {
  final List<DeviceModel> devices;
  final int total;
  final int currentPage;
  final int pageSize;
  final String keyword;
  final String selectedGroupGuid;
  final String selectedStatus;
  final String selectedVip;
  final String selectedVersion;
  final String? sortBy;
  final String? sortOrder;
  final bool isActionInProgress;
  final String? actionMessage;

  DeviceLoaded({
    required this.devices,
    required this.total,
    required this.currentPage,
    required this.pageSize,
    this.keyword = '',
    this.selectedGroupGuid = '',
    this.selectedStatus = '',
    this.selectedVip = '',
    this.selectedVersion = '',
    this.sortBy,
    this.sortOrder,
    this.isActionInProgress = false,
    this.actionMessage,
  });

  DeviceLoaded copyWith({
    List<DeviceModel>? devices,
    int? total,
    int? currentPage,
    int? pageSize,
    String? keyword,
    String? selectedGroupGuid,
    String? selectedStatus,
    String? selectedVip,
    String? selectedVersion,
    String? sortBy,
    String? sortOrder,
    bool? isActionInProgress,
    String? actionMessage,
  }) {
    return DeviceLoaded(
      devices: devices ?? this.devices,
      total: total ?? this.total,
      currentPage: currentPage ?? this.currentPage,
      pageSize: pageSize ?? this.pageSize,
      keyword: keyword ?? this.keyword,
      selectedGroupGuid: selectedGroupGuid ?? this.selectedGroupGuid,
      selectedStatus: selectedStatus ?? this.selectedStatus,
      selectedVip: selectedVip ?? this.selectedVip,
      selectedVersion: selectedVersion ?? this.selectedVersion,
      sortBy: sortBy ?? this.sortBy,
      sortOrder: sortOrder ?? this.sortOrder,
      isActionInProgress: isActionInProgress ?? this.isActionInProgress,
      actionMessage: actionMessage,
    );
  }
}

class DeviceError extends DeviceState {
  final String message;
  DeviceError(this.message);
}

class DeviceBloc extends Bloc<DeviceEvent, DeviceState> {
  final DeviceRepository _repository;

  int _currentPage = 1;
  int _pageSize = 10;
  String _keyword = '';
  String _groupGuid = '';
  String _status = '';
  String _vip = '';
  String _version = '';
  String _protocolVersion = '';
  String? _sortBy;
  String? _sortOrder;

  DeviceBloc(this._repository) : super(DeviceInitial()) {
    on<DeviceFetchRequested>(_onFetchRequested);
    on<DeviceAssignGroupRequested>(_onAssignGroupRequested);
    on<DeviceDeleteRequested>(_onDeleteRequested);
    on<DeviceToggleStatusRequested>(_onToggleStatusRequested);
    on<DeviceAutoPasswordToggled>(_onAutoPasswordToggled);
    on<DeviceNoteUpdated>(_onNoteUpdated);
    on<DeviceWakeOnLanRequested>(_onWakeOnLanRequested);
    on<DeviceBulkWakeOnLanRequested>(_onBulkWakeOnLanRequested);
  }

  void _onAutoPasswordToggled(
      DeviceAutoPasswordToggled event, Emitter<DeviceState> emit) {
    // Legacy static/auto passwords are disabled under Dual Principal Ed25519 JWT.
  }

  Future<void> _onNoteUpdated(
      DeviceNoteUpdated event, Emitter<DeviceState> emit) async {
    if (state is DeviceLoaded) {
      final current = state as DeviceLoaded;
      final updatedList = current.devices.map((d) {
        if (d.deviceCode == event.deviceCode) {
          return d.copyWith(note: event.note);
        }
        return d;
      }).toList();
      emit(current.copyWith(devices: updatedList));
    }
    try {
      await _repository.updateNote(event.deviceCode, event.note);
    } catch (_) {}
  }

  Future<void> _onFetchRequested(
      DeviceFetchRequested event, Emitter<DeviceState> emit) async {
    _currentPage = event.page;
    _pageSize = event.pageSize;
    _keyword = event.keyword ?? _keyword;
    _groupGuid = event.groupGuid ?? _groupGuid;
    _status = event.status ?? _status;
    _vip = event.vip ?? _vip;
    _version = event.version ?? _version;
    _protocolVersion = event.protocolVersion ?? _protocolVersion;
    if (event.sortBy != null) {
      _sortBy = event.sortBy!.isEmpty ? null : event.sortBy;
    }
    if (event.sortOrder != null) {
      _sortOrder = event.sortOrder!.isEmpty ? null : event.sortOrder;
    }

    emit(DeviceLoading());
    try {
      final res = await _repository.getDevices(
        current: _currentPage,
        size: _pageSize,
        keyword: _keyword,
        groupGuid: _groupGuid,
        status: _status,
        vip: _vip,
        version: _version,
        protocolVersion: _protocolVersion,
        sortBy: _sortBy,
        sortOrder: _sortOrder,
      );
      var records = List<DeviceModel>.from(res.records);
      if (_sortBy != null && _sortBy!.isNotEmpty) {
        records.sort((a, b) {
          int cmp = 0;
          switch (_sortBy) {
            case 'hostname':
            case 'name':
              cmp = a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
              break;
            case 'device_code':
            case 'id':
              cmp = a.deviceCode.compareTo(b.deviceCode);
              break;
            case 'updated_at':
              final aTime = a.updatedAt.isNotEmpty ? a.updatedAt : a.createdAt;
              final bTime = b.updatedAt.isNotEmpty ? b.updatedAt : b.createdAt;
              cmp = aTime.compareTo(bTime);
              break;
            case 'created_at':
              cmp = a.createdAt.compareTo(b.createdAt);
              break;
            case 'status':
              cmp = (a.isOnline ? 1 : 0).compareTo(b.isOnline ? 1 : 0);
              break;
            default:
              cmp = (b.isOnline ? 1 : 0).compareTo(a.isOnline ? 1 : 0);
          }
          return _sortOrder == 'desc' ? -cmp : cmp;
        });
      }
      emit(DeviceLoaded(
        devices: records,
        total: res.total,
        currentPage: _currentPage,
        pageSize: _pageSize,
        keyword: _keyword,
        selectedGroupGuid: _groupGuid,
        selectedStatus: _status,
        selectedVip: _vip,
        selectedVersion: _version,
        sortBy: _sortBy,
        sortOrder: _sortOrder,
      ));
    } catch (e) {
      emit(DeviceError(e.toString()));
    }
  }

  Future<void> _onAssignGroupRequested(
      DeviceAssignGroupRequested event, Emitter<DeviceState> emit) async {
    final currentState = state;
    if (currentState is DeviceLoaded) {
      emit(currentState.copyWith(isActionInProgress: true));
    }
    try {
      final success =
          await _repository.assignGroup(event.deviceIds, event.groupGuid);
      if (success) {
        add(DeviceFetchRequested(page: _currentPage, pageSize: _pageSize));
      } else {
        if (currentState is DeviceLoaded) {
          emit(currentState.copyWith(
              isActionInProgress: false,
              actionMessage: 'Chuyển nhóm thất bại'));
        }
      }
    } catch (e) {
      if (currentState is DeviceLoaded) {
        emit(currentState.copyWith(
            isActionInProgress: false, actionMessage: 'Lỗi: $e'));
      } else {
        emit(DeviceError(e.toString()));
      }
    }
  }

  Future<void> _onDeleteRequested(
      DeviceDeleteRequested event, Emitter<DeviceState> emit) async {
    final currentState = state;
    if (currentState is DeviceLoaded) {
      emit(currentState.copyWith(isActionInProgress: true));
    }
    try {
      final success = await _repository.deleteDevices(event.deviceIds);
      if (success) {
        add(DeviceFetchRequested(page: _currentPage, pageSize: _pageSize));
      } else {
        if (currentState is DeviceLoaded) {
          emit(currentState.copyWith(
              isActionInProgress: false,
              actionMessage: 'Xóa thiết bị thất bại'));
        }
      }
    } catch (e) {
      if (currentState is DeviceLoaded) {
        emit(currentState.copyWith(
            isActionInProgress: false, actionMessage: 'Lỗi: $e'));
      } else {
        emit(DeviceError(e.toString()));
      }
    }
  }

  Future<void> _onToggleStatusRequested(
      DeviceToggleStatusRequested event, Emitter<DeviceState> emit) async {
    try {
      if (event.enable) {
        await _repository.enableDevice(event.id);
      } else {
        await _repository.disableDevice(event.id);
      }
      add(DeviceFetchRequested(page: _currentPage, pageSize: _pageSize));
    } catch (e) {
      emit(DeviceError(e.toString()));
    }
  }

  Future<void> _onWakeOnLanRequested(
      DeviceWakeOnLanRequested event, Emitter<DeviceState> emit) async {
    try {
      final res = await _repository.wakeOnLan(event.deviceCode,
          customMac: event.customMac);
      event.onResult?.call(res);
    } catch (e) {
      event.onResult
          ?.call({'success': false, 'message': e.toString(), 'sentCount': 0});
    }
  }

  Future<void> _onBulkWakeOnLanRequested(
      DeviceBulkWakeOnLanRequested event, Emitter<DeviceState> emit) async {
    final currentState = state;
    if (currentState is DeviceLoaded) {
      emit(currentState.copyWith(isActionInProgress: true));
    }
    try {
      final res = await _repository.bulkWakeOnLan(event.deviceIds);
      event.onResult?.call(res);
      if (currentState is DeviceLoaded) {
        emit(currentState.copyWith(isActionInProgress: false));
      }
    } catch (e) {
      event.onResult
          ?.call({'success': false, 'message': e.toString(), 'sentCount': 0});
      if (currentState is DeviceLoaded) {
        emit(currentState.copyWith(isActionInProgress: false));
      }
    }
  }
}

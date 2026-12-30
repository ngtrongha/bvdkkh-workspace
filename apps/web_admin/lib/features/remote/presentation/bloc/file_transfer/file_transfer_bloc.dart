import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/protocol/bvdkkh_remote_protocol.dart';
import '../../../data/services/file_transfer_service.dart';
import 'file_transfer_event.dart';
import 'file_transfer_state.dart';

class FileTransferBloc extends Bloc<FileTransferEvent, FileTransferState> {
  final FileTransferService _service;
  StreamSubscription<FileTransferProgress>? _progressSubscription;

  FileTransferBloc(this._service, {String initialPath = r'C:\'})
      : super(FileTransferState(
            currentPath: initialPath, history: [initialPath])) {
    on<FileTransferLoadDir>(_onLoadDir);
    on<FileTransferRefresh>(_onRefresh);
    on<FileTransferNavigateUp>(_onNavigateUp);
    on<FileTransferDownloadFile>(_onDownloadFile);
    on<FileTransferUploadFile>(_onUploadFile);
    on<FileTransferCreateDir>(_onCreateDir);
    on<FileTransferDeleteEntry>(_onDeleteEntry);
    on<FileTransferRenameEntry>(_onRenameEntry);
    on<FileTransferProgressUpdated>(_onProgressUpdated);
    on<FileTransferSearchFilter>(_onSearchFilter);

    _progressSubscription = _service.progressStream.listen((progress) {
      add(FileTransferProgressUpdated(progress));
    });

    // Initial load
    add(FileTransferLoadDir(initialPath));
  }

  Future<void> _onLoadDir(
      FileTransferLoadDir event, Emitter<FileTransferState> emit) async {
    emit(state.copyWith(isLoading: true, clearError: true));
    try {
      final entries = await _service.readDirectory(event.path);
      // Sort entries: directories first, then files alphabetically
      entries.sort((a, b) {
        final aIsDir = a.entryType == BvdkkhFileEntryType.dir ||
            a.entryType == BvdkkhFileEntryType.dir ||
            a.entryType == BvdkkhFileEntryType.symlink;
        final bIsDir = b.entryType == BvdkkhFileEntryType.dir ||
            b.entryType == BvdkkhFileEntryType.dir ||
            b.entryType == BvdkkhFileEntryType.symlink;
        if (aIsDir && !bIsDir) return -1;
        if (!aIsDir && bIsDir) return 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

      List<String> newHistory = List.from(state.history);
      if (!newHistory.contains(event.path)) {
        newHistory.add(event.path);
      }

      emit(state.copyWith(
        currentPath: event.path,
        entries: entries,
        history: newHistory,
        isLoading: false,
      ));
    } catch (e) {
      emit(state.copyWith(
        isLoading: false,
        errorMessage:
            'Lỗi tải thư mục: ${e.toString().replaceAll("Exception: ", "")}',
      ));
    }
  }

  Future<void> _onRefresh(
      FileTransferRefresh event, Emitter<FileTransferState> emit) async {
    add(FileTransferLoadDir(state.currentPath));
  }

  void _onNavigateUp(
      FileTransferNavigateUp event, Emitter<FileTransferState> emit) {
    final current = state.currentPath.replaceAll('/', r'\');
    if (current == r'C:\' ||
        current == r'C:' ||
        current == '/' ||
        current.isEmpty) {
      return;
    }

    final separator = state.currentPath.contains('/') ? '/' : r'\';
    final parts =
        state.currentPath.split(separator).where((p) => p.isNotEmpty).toList();

    if (parts.length <= 1) {
      final root = state.currentPath.startsWith('/')
          ? '/'
          : (parts.first.contains(':') ? '${parts.first}$separator' : r'C:\');
      add(FileTransferLoadDir(root));
    } else {
      parts.removeLast();
      String parentPath = parts.join(separator);
      if (state.currentPath.startsWith('/') && !parentPath.startsWith('/')) {
        parentPath = '/$parentPath';
      } else if (parentPath.endsWith(':')) {
        parentPath = '$parentPath$separator';
      }
      add(FileTransferLoadDir(parentPath));
    }
  }

  Future<void> _onDownloadFile(
      FileTransferDownloadFile event, Emitter<FileTransferState> emit) async {
    final separator = state.currentPath.contains('/') ? '/' : r'\';
    final cleanPath = state.currentPath.endsWith(separator)
        ? state.currentPath
        : '${state.currentPath}$separator';
    final fullPath = '$cleanPath${event.entry.name}';

    try {
      await _service.downloadFile(fullPath, event.entry.name);
    } catch (e) {
      emit(state.copyWith(errorMessage: 'Lỗi tải xuống: $e'));
    }
  }

  Future<void> _onUploadFile(
      FileTransferUploadFile event, Emitter<FileTransferState> emit) async {
    try {
      await _service.uploadFile(state.currentPath, event.filename, event.bytes);
      add(FileTransferRefresh());
    } catch (e) {
      emit(state.copyWith(errorMessage: 'Lỗi tải lên: $e'));
    }
  }

  void _onCreateDir(
      FileTransferCreateDir event, Emitter<FileTransferState> emit) {
    final separator = state.currentPath.contains('/') ? '/' : r'\';
    final cleanPath = state.currentPath.endsWith(separator)
        ? state.currentPath
        : '${state.currentPath}$separator';
    final fullPath = '$cleanPath${event.name}';

    _service.createDirectory(fullPath);
    // Refresh after short delay
    Future.delayed(const Duration(milliseconds: 500),
        () => add(const FileTransferRefresh()));
  }

  void _onDeleteEntry(
      FileTransferDeleteEntry event, Emitter<FileTransferState> emit) {
    final separator = state.currentPath.contains('/') ? '/' : r'\';
    final cleanPath = state.currentPath.endsWith(separator)
        ? state.currentPath
        : '${state.currentPath}$separator';
    final fullPath = '$cleanPath${event.entry.name}';

    final isDir = event.entry.entryType == BvdkkhFileEntryType.dir ||
        event.entry.entryType == BvdkkhFileEntryType.symlink;
    if (isDir) {
      _service.removeDirectory(fullPath);
    } else {
      _service.removeFile(fullPath);
    }
    Future.delayed(const Duration(milliseconds: 500),
        () => add(const FileTransferRefresh()));
  }

  void _onRenameEntry(
      FileTransferRenameEntry event, Emitter<FileTransferState> emit) {
    final separator = state.currentPath.contains('/') ? '/' : r'\';
    final cleanPath = state.currentPath.endsWith(separator)
        ? state.currentPath
        : '${state.currentPath}$separator';
    final fullPath = '$cleanPath${event.entry.name}';

    _service.rename(fullPath, event.newName);
    Future.delayed(const Duration(milliseconds: 500),
        () => add(const FileTransferRefresh()));
  }

  void _onProgressUpdated(
      FileTransferProgressUpdated event, Emitter<FileTransferState> emit) {
    final updatedTransfers =
        Map<int, FileTransferProgress>.from(state.activeTransfers);
    if (event.progress.isCompleted) {
      updatedTransfers.remove(event.progress.id);
    } else {
      updatedTransfers[event.progress.id] = event.progress;
    }
    emit(state.copyWith(activeTransfers: updatedTransfers));
  }

  void _onSearchFilter(
      FileTransferSearchFilter event, Emitter<FileTransferState> emit) {
    emit(state.copyWith(searchQuery: event.query));
  }

  @override
  Future<void> close() {
    _progressSubscription?.cancel();
    _service.dispose();
    return super.close();
  }
}

import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../chat/providers/chat_providers.dart';
import '../domain/remote_models.dart';

final class RemoteFileTransferState {
  const RemoteFileTransferState({
    this.targetDeviceCode,
    this.currentPath = '',
    this.entries = const [],
    this.transfers = const {},
    this.loading = false,
    this.error,
  });

  final String? targetDeviceCode;
  final String currentPath;
  final List<RemoteFileEntry> entries;
  final Map<int, RemoteTransferItem> transfers;
  final bool loading;
  final String? error;

  RemoteFileTransferState copyWith({
    String? targetDeviceCode,
    String? currentPath,
    List<RemoteFileEntry>? entries,
    Map<int, RemoteTransferItem>? transfers,
    bool? loading,
    String? error,
    bool clearError = false,
  }) => RemoteFileTransferState(
    targetDeviceCode: targetDeviceCode ?? this.targetDeviceCode,
    currentPath: currentPath ?? this.currentPath,
    entries: entries ?? this.entries,
    transfers: transfers ?? this.transfers,
    loading: loading ?? this.loading,
    error: clearError ? null : (error ?? this.error),
  );
}

/// Replaces legacy `FileTransferBloc` with a Riverpod 3 `Notifier`.
class RemoteFileTransferController extends Notifier<RemoteFileTransferState> {
  @override
  RemoteFileTransferState build() => const RemoteFileTransferState();

  void listDir({
    required String targetDeviceCode,
    String path = '',
    bool includeHidden = false,
  }) {
    state = state.copyWith(
      targetDeviceCode: targetDeviceCode,
      currentPath: path,
      loading: true,
      clearError: true,
    );
    ref
        .read(rustCoreServiceProvider)
        .remoteListDir(
          target: targetDeviceCode,
          path: path,
          includeHidden: includeHidden,
        );
  }

  void uploadFile({
    required String targetDeviceCode,
    required String localPath,
    required String remoteDir,
  }) {
    final tid = ref
        .read(rustCoreServiceProvider)
        .remoteUploadFile(
          target: targetDeviceCode,
          localPath: localPath,
          remoteDir: remoteDir,
        );
    if (tid > 0) {
      final next = Map<int, RemoteTransferItem>.from(state.transfers);
      next[tid] = RemoteTransferItem(
        transferId: tid,
        direction: 'upload',
        transferred: 0,
        total: 0,
      );
      state = state.copyWith(transfers: next, clearError: true);
    }
  }

  void downloadFile({
    required String targetDeviceCode,
    required String remotePath,
    required String localPath,
  }) {
    final tid = ref
        .read(rustCoreServiceProvider)
        .remoteDownloadFile(
          target: targetDeviceCode,
          remotePath: remotePath,
          localPath: localPath,
        );
    if (tid > 0) {
      final next = Map<int, RemoteTransferItem>.from(state.transfers);
      next[tid] = RemoteTransferItem(
        transferId: tid,
        direction: 'download',
        transferred: 0,
        total: 0,
      );
      state = state.copyWith(transfers: next, clearError: true);
    }
  }

  void mkdir({required String targetDeviceCode, required String remotePath}) {
    ref
        .read(rustCoreServiceProvider)
        .remoteMkdir(target: targetDeviceCode, remotePath: remotePath);
  }

  void deletePath({
    required String targetDeviceCode,
    required String remotePath,
  }) {
    ref
        .read(rustCoreServiceProvider)
        .remoteDeletePath(target: targetDeviceCode, remotePath: remotePath);
  }

  void cancelTransfer({
    required String targetDeviceCode,
    required int transferId,
  }) {
    ref
        .read(rustCoreServiceProvider)
        .remoteCancelTransfer(
          target: targetDeviceCode,
          transferId: transferId,
        );
    final next = Map<int, RemoteTransferItem>.from(state.transfers)
      ..remove(transferId);
    state = state.copyWith(transfers: next);
  }

  void handleBridgeEvent(String kind, String dataJson) {
    final decoded = jsonDecode(dataJson);
    if (decoded is! Map<String, dynamic>) return;
    switch (kind) {
      case 'file_dir_list':
        final rawEntries = decoded['entries'];
        final entries = rawEntries is List
            ? rawEntries
                  .whereType<Map<String, dynamic>>()
                  .map(RemoteFileEntry.fromJson)
                  .toList()
            : const <RemoteFileEntry>[];
        state = state.copyWith(
          currentPath: decoded['path'] as String? ?? state.currentPath,
          entries: entries,
          loading: false,
          clearError: true,
        );
      case 'file_progress':
        final tid = (decoded['transfer_id'] as num?)?.toInt() ?? 0;
        if (tid <= 0) return;
        final next = Map<int, RemoteTransferItem>.from(state.transfers);
        next[tid] = RemoteTransferItem(
          transferId: tid,
          direction: decoded['direction'] as String? ?? 'upload',
          transferred: (decoded['transferred'] as num?)?.toInt() ?? 0,
          total: (decoded['total'] as num?)?.toInt() ?? 0,
        );
        state = state.copyWith(transfers: next);
      case 'file_done':
        final tid = (decoded['transfer_id'] as num?)?.toInt() ?? 0;
        final total = (decoded['total_bytes'] as num?)?.toInt() ?? 0;
        final next = Map<int, RemoteTransferItem>.from(state.transfers);
        final prev = next[tid];
        next[tid] = (prev ??
                RemoteTransferItem(
                  transferId: tid,
                  direction: 'upload',
                  transferred: total,
                  total: total,
                ))
            .copyWith(transferred: total, total: total, done: true);
        state = state.copyWith(transfers: next);
      case 'file_error':
        final msg = decoded['message'] as String? ?? 'Lỗi truyền tệp';
        final tid = (decoded['transfer_id'] as num?)?.toInt();
        final next = Map<int, RemoteTransferItem>.from(state.transfers);
        if (tid != null && next.containsKey(tid)) {
          next[tid] = next[tid]!.copyWith(error: msg);
        }
        state = state.copyWith(
          loading: false,
          error: msg,
          transfers: next,
        );
    }
  }
}

final remoteFileTransferProvider =
    NotifierProvider<RemoteFileTransferController, RemoteFileTransferState>(
      RemoteFileTransferController.new,
    );

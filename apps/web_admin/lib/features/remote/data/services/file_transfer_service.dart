import 'dart:async';
import 'dart:typed_data';
import '../protocol/bvdkkh_remote_protocol.dart';
import 'file_download_helper.dart';
import 'bvdkkh_remote_connection.dart';

class FileTransferProgress {
  final int id;
  final String filename;
  final bool isUpload;
  final int transferredBytes;
  final int totalBytes;
  final double percentage;
  final double speedBytesPerSec;
  final String? error;
  final bool isCompleted;

  const FileTransferProgress({
    required this.id,
    required this.filename,
    required this.isUpload,
    required this.transferredBytes,
    required this.totalBytes,
    required this.percentage,
    this.speedBytesPerSec = 0,
    this.error,
    this.isCompleted = false,
  });
}

/// High-speed bidirectional file transfer service over BVDKKH-Remote clean-room protocol.
class FileTransferService {
  final BvdkkhRemoteConnection _parentConnection;
  late final BvdkkhRemoteConnection _connection;
  final bool _isDedicated;
  int _nextActionId = 100;

  StreamSubscription<BvdkkhFileResponse>? _subscription;
  final StreamController<FileTransferProgress> _progressController =
      StreamController<FileTransferProgress>.broadcast();

  // Pending directory reads: Map<normalizedPath, Completer> + FIFO fallback
  final Map<String, Completer<List<BvdkkhFileEntry>>> _pendingDirReadsByPath = {};
  final List<Completer<List<BvdkkhFileEntry>>> _pendingDirReadsQueue = [];

  // Active Downloads: Map<id, _DownloadJob>
  final Map<int, _DownloadJob> _activeDownloads = {};

  // Active Uploads: Map<id, _UploadJob>
  final Map<int, _UploadJob> _activeUploads = {};

  FileTransferService(this._parentConnection)
      : _isDedicated = !_parentConnection.config.isFileTransfer &&
            _parentConnection.status != ConnectionStatus.connected {
    if (_isDedicated) {
      final fileConfig = _parentConnection.config.copyWith(
        isFileTransfer: true,
        storedPassword: _parentConnection.authenticatedPassword,
      );
      _connection = BvdkkhRemoteConnection(fileConfig);
    } else {
      _connection = _parentConnection;
    }
    _subscription = _connection.fileResponseStream.listen(_handleFileResponse);
  }

  BvdkkhRemoteConnection get connection => _connection;

  Stream<FileTransferProgress> get progressStream => _progressController.stream;

  Future<void> _ensureConnected() async {
    if (_connection.status == ConnectionStatus.connected) {
      return;
    }
    if (_connection.status == ConnectionStatus.idle ||
        _connection.status == ConnectionStatus.disconnected ||
        _connection.status == ConnectionStatus.error) {
      _connection.start();
    }
    if (_connection.status != ConnectionStatus.connected) {
      try {
        await _connection.statusStream
            .firstWhere((s) =>
                s == ConnectionStatus.connected ||
                s == ConnectionStatus.error)
            .timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
  }

  int _generateId() => _nextActionId++;

  void _handleFileResponse(BvdkkhFileResponse resp) {
    if (resp.hasDir) {
      final dir = resp.dir!;
      final normalized = _normalizePath(dir.path);
      Completer<List<BvdkkhFileEntry>>? completer =
          _pendingDirReadsByPath.remove(normalized);
      if (completer == null && _pendingDirReadsQueue.isNotEmpty) {
        completer = _pendingDirReadsQueue.removeAt(0);
      }
      if (completer != null && !completer.isCompleted) {
        completer.complete(dir.entries);
      }
    } else if (resp.hasBlock) {
      final block = resp.block!;
      final job = _activeDownloads[block.id];
      if (job != null) {
        job.chunks.add(Uint8List.fromList(block.data));
        job.receivedBytes += block.data.length;

        // Calculate real-time transfer speed
        final now = DateTime.now();
        final elapsedSec =
            now.difference(job.startTime).inMilliseconds / 1000.0;
        final speed =
            elapsedSec > 0.05 ? (job.receivedBytes / elapsedSec) : 0.0;

        _emitProgress(job.id, job.filename, false, job.receivedBytes,
            job.totalSize, speed);
      }
    } else if (resp.hasDone) {
      final done = resp.done!;
      final job = _activeDownloads.remove(done.id);
      if (job != null) {
        // Assemble complete file with pre-allocated memory buffer
        final totalLength =
            job.chunks.fold<int>(0, (sum, chunk) => sum + chunk.length);
        final completeBytes = Uint8List(totalLength);
        int offset = 0;
        for (final chunk in job.chunks) {
          completeBytes.setRange(offset, offset + chunk.length, chunk);
          offset += chunk.length;
        }

        // Trigger browser download via Blob URL
        triggerWebFileDownload(job.filename, completeBytes);

        _emitProgress(job.id, job.filename, false, totalLength, totalLength, 0,
            isCompleted: true);
        if (!job.completer.isCompleted) {
          job.completer.complete();
        }
      }

      final upJob = _activeUploads.remove(done.id);
      if (upJob != null) {
        _emitProgress(
            upJob.id, upJob.filename, true, upJob.totalSize, upJob.totalSize, 0,
            isCompleted: true);
        if (!upJob.completer.isCompleted) {
          upJob.completer.complete();
        }
      }
    } else if (resp.hasError) {
      final err = resp.error!;
      final dJob = _activeDownloads.remove(err.id);
      if (dJob != null) {
        _emitProgress(dJob.id, dJob.filename, false, dJob.receivedBytes,
            dJob.totalSize, 0,
            error: err.error);
        if (!dJob.completer.isCompleted) {
          dJob.completer.completeError(Exception(err.error));
        }
      }
      final uJob = _activeUploads.remove(err.id);
      if (uJob != null) {
        _emitProgress(
            uJob.id, uJob.filename, true, uJob.sentBytes, uJob.totalSize, 0,
            error: err.error);
        if (!uJob.completer.isCompleted) {
          uJob.completer.completeError(Exception(err.error));
        }
      }
    }
  }

  void _emitProgress(
    int id,
    String filename,
    bool isUpload,
    int transferred,
    int total,
    double speed, {
    String? error,
    bool isCompleted = false,
  }) {
    final pct = total > 0 ? (transferred / total).clamp(0.0, 1.0) : 0.0;
    _progressController.add(FileTransferProgress(
      id: id,
      filename: filename,
      isUpload: isUpload,
      transferredBytes: transferred,
      totalBytes: total,
      percentage: pct,
      speedBytesPerSec: speed,
      error: error,
      isCompleted: isCompleted,
    ));
  }

  String _normalizePath(String path) {
    return path.replaceAll(r'\', '/').toLowerCase().trim();
  }

  /// Lists files and directories at [path].
  Future<List<BvdkkhFileEntry>> readDirectory(String path,
      {bool includeHidden = false}) async {
    await _ensureConnected();
    final requestId = _generateId();
    final completer = Completer<List<BvdkkhFileEntry>>();
    final normalized = _normalizePath(path);
    _pendingDirReadsByPath[normalized] = completer;
    _pendingDirReadsQueue.add(completer);

    _connection.sendFileAction({
      'type': 'read_dir',
      'request_id': requestId,
      'path': path,
      'include_hidden': includeHidden,
    });

    return completer.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () {
        _pendingDirReadsByPath.remove(normalized);
        _pendingDirReadsQueue.remove(completer);
        throw TimeoutException(
            'Không thể tải danh sách thư mục từ máy từ xa (Timeout)');
      },
    );
  }

  /// Creates a new directory on the remote machine.
  Future<void> createDirectory(String path) async {
    await _ensureConnected();
    final requestId = _generateId();
    _connection.sendFileAction({
      'type': 'create_dir',
      'request_id': requestId,
      'path': path,
    });
  }

  /// Deletes a file on the remote machine.
  Future<void> removeFile(String path) async {
    await _ensureConnected();
    final requestId = _generateId();
    _connection.sendFileAction({
      'type': 'remove_file',
      'request_id': requestId,
      'path': path,
    });
  }

  /// Deletes a directory on the remote machine.
  Future<void> removeDirectory(String path, {bool recursive = true}) async {
    await _ensureConnected();
    final requestId = _generateId();
    _connection.sendFileAction({
      'type': 'remove_dir',
      'request_id': requestId,
      'path': path,
      'recursive': recursive,
    });
  }

  /// Renames a remote file or folder.
  Future<void> rename(String path, String newName) async {
    await _ensureConnected();
    final requestId = _generateId();
    _connection.sendFileAction({
      'type': 'rename',
      'request_id': requestId,
      'path': path,
      'new_name': newName,
    });
  }

  /// Downloads a file from remote host to local client.
  Future<void> downloadFile(String remoteFilePath, String filename) async {
    await _ensureConnected();
    final transferId = _generateId();
    final job = _DownloadJob(
        id: transferId, filename: filename, completer: Completer<void>());
    _activeDownloads[transferId] = job;

    _connection.sendFileAction({
      'type': 'download_start',
      'transfer_id': transferId,
      'remote_path': remoteFilePath,
    });

    return job.completer.future;
  }

  /// Uploads a file from local client to remote directory using binary 64KB chunks.
  Future<void> uploadFile(
      String remoteDirectoryPath, String filename, Uint8List fileBytes) async {
    await _ensureConnected();
    final transferId = _generateId();
    final job = _UploadJob(
      id: transferId,
      filename: filename,
      totalSize: fileBytes.length,
      completer: Completer<void>(),
    );
    _activeUploads[transferId] = job;

    _connection.sendFileAction({
      'type': 'upload_start',
      'transfer_id': transferId,
      'remote_dir': remoteDirectoryPath,
      'filename': filename,
      'total_bytes': fileBytes.length,
    });

    const chunkSize = BvdkkhProtocolConstants.maxFileChunkBytes;
    int offset = 0;
    int chunkIndex = 0;

    await Future.delayed(const Duration(milliseconds: 60));

    job.startTime = DateTime.now();

    while (offset < fileBytes.length) {
      final end = (offset + chunkSize < fileBytes.length)
          ? offset + chunkSize
          : fileBytes.length;

      final chunkData = Uint8List.sublistView(fileBytes, offset, end);
      final isLast = end == fileBytes.length;

      _connection.sendFileChunk(BvdkkhFileChunk(
        transferId: transferId,
        offset: offset,
        isLast: isLast,
        data: chunkData,
      ));

      job.sentBytes = end;

      final now = DateTime.now();
      final elapsedSec = now.difference(job.startTime).inMilliseconds / 1000.0;
      final speed = elapsedSec > 0.05 ? (job.sentBytes / elapsedSec) : 0.0;

      _emitProgress(
          transferId, filename, true, end, fileBytes.length, speed);

      offset = end;
      chunkIndex++;

      if (chunkIndex % 4 == 0) {
        await Future.delayed(Duration.zero);
      }
    }

    _connection.sendFileAction({
      'type': 'transfer_done',
      'transfer_id': transferId,
      'total_bytes': fileBytes.length,
    });

    _emitProgress(
        transferId, filename, true, fileBytes.length, fileBytes.length, 0,
        isCompleted: true);
    if (!job.completer.isCompleted) {
      job.completer.complete();
    }
  }

  void cancelTransfer(int id) {
    _activeDownloads.remove(id);
    _activeUploads.remove(id);
    _connection.sendFileAction({
      'type': 'transfer_cancel',
      'transfer_id': id,
    });
  }

  void dispose() {
    _subscription?.cancel();
    _progressController.close();
    _pendingDirReadsByPath.clear();
    _pendingDirReadsQueue.clear();
    _activeDownloads.clear();
    _activeUploads.clear();
    if (_isDedicated) {
      _connection.dispose();
    }
  }
}

class _DownloadJob {
  final int id;
  final String filename;
  final Completer<void> completer;
  int totalSize = 0;
  int receivedBytes = 0;
  DateTime startTime = DateTime.now();
  final List<Uint8List> chunks = [];

  _DownloadJob(
      {required this.id, required this.filename, required this.completer});
}

class _UploadJob {
  final int id;
  final String filename;
  final int totalSize;
  final Completer<void> completer;
  int sentBytes = 0;
  DateTime startTime = DateTime.now();

  _UploadJob({
    required this.id,
    required this.filename,
    required this.totalSize,
    required this.completer,
  });
}

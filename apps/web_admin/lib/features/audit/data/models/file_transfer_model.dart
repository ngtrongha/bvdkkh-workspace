// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'dart:convert';

class FileTransferItem {
  final String name;
  final int size;

  const FileTransferItem({
    required this.name,
    required this.size,
  });

  String get baseName {
    final cleaned = name.trim().replaceAll(r'\', '/').replaceAll(RegExp(r'/+$'), '');
    if (cleaned.isEmpty) return '—';
    final idx = cleaned.lastIndexOf('/');
    return idx >= 0 ? cleaned.substring(idx + 1) : cleaned;
  }

  String get formattedSize => FileTransferModel.formatBytes(size);
}

class FileTransferModel {
  final int id;
  final String deviceCode;
  final String toHostname;
  final String peerId;
  final String peerName;
  final String peerIp;
  final String path;
  final String rawPath;
  final int type; // 1: Upload (RemoteReceive), 0/2: Download (RemoteSend)
  final String createdAt;
  final String uuid;
  final bool isClipboard;
  final int fileCount;
  final int totalSize;
  final List<FileTransferItem> files;

  const FileTransferModel({
    required this.id,
    required this.deviceCode,
    required this.toHostname,
    required this.peerId,
    this.peerName = '',
    this.peerIp = '',
    required this.path,
    this.rawPath = '',
    required this.type,
    required this.createdAt,
    this.uuid = '',
    this.isClipboard = false,
    this.fileCount = 0,
    this.totalSize = 0,
    this.files = const [],
  });

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  factory FileTransferModel.fromJson(Map<String, dynamic> json) {
    String rawPath = json['raw_path']?.toString() ?? json['path']?.toString() ?? '';
    String resolvedPath = json['path']?.toString() ?? '';
    String peerName = json['peer_name']?.toString() ?? '';
    String peerIp = json['peer_ip']?.toString() ?? '';
    bool isFile = json['is_file'] == true;
    bool isClipboard = json['is_clipboard'] == true;
    int fileCount = (json['file_count'] as num?)?.toInt() ?? 0;
    int totalSize = (json['total_size'] as num?)?.toInt() ?? 0;
    final List<FileTransferItem> parsedFiles = [];

    // 1. Parse pre-parsed files array from backend if available
    final rawFilesList = json['files'];
    if (rawFilesList is List) {
      for (final item in rawFilesList) {
        if (item is Map) {
          final fName = item['name']?.toString().trim() ?? '';
          final fSize = (item['size'] as num?)?.toInt() ??
              int.tryParse(item['size']?.toString() ?? '0') ??
              0;
          if (fName.isNotEmpty || fSize > 0) {
            parsedFiles.add(FileTransferItem(name: fName, size: fSize));
          }
        } else if (item is List && item.isNotEmpty) {
          final fName = item[0]?.toString().trim() ?? '';
          final fSize = item.length > 1
              ? ((item[1] as num?)?.toInt() ??
                  int.tryParse(item[1]?.toString() ?? '0') ??
                  0)
              : 0;
          if (fName.isNotEmpty || fSize > 0) {
            parsedFiles.add(FileTransferItem(name: fName, size: fSize));
          }
        }
      }
    }

    // 2. Fallback: parse raw `info` JSON string if `files` was not pre-populated
    final infoStr = json['info']?.toString().trim() ?? '';
    if (infoStr.isNotEmpty && infoStr.startsWith('{')) {
      try {
        final infoMap = jsonDecode(infoStr);
        if (infoMap is Map<String, dynamic>) {
          if (peerName.isEmpty) {
            peerName = infoMap['name']?.toString().trim() ?? '';
          }
          if (peerIp.isEmpty) {
            peerIp = infoMap['ip']?.toString().trim() ?? '';
          }
          if (fileCount <= 0) {
            fileCount = (infoMap['num'] as num?)?.toInt() ?? 0;
          }
          if (infoMap['is_clipboard'] == true) {
            isClipboard = true;
          }
          if (parsedFiles.isEmpty && infoMap['files'] is List) {
            for (final item in infoMap['files'] as List) {
              if (item is List && item.isNotEmpty) {
                var fName = item[0]?.toString().trim() ?? '';
                final fSize = item.length > 1
                    ? ((item[1] as num?)?.toInt() ??
                        int.tryParse(item[1]?.toString() ?? '0') ??
                        0)
                    : 0;
                if (fName.isEmpty && isFile && resolvedPath.trim().isNotEmpty) {
                  final clean = resolvedPath
                      .trim()
                      .replaceAll(r'\', '/')
                      .replaceAll(RegExp(r'/+$'), '');
                  final idx = clean.lastIndexOf('/');
                  fName = idx >= 0 ? clean.substring(idx + 1) : clean;
                }
                if (fName.isNotEmpty || fSize > 0) {
                  parsedFiles.add(FileTransferItem(name: fName, size: fSize));
                }
              }
            }
          }
        }
      } catch (_) {}
    }

    if (totalSize <= 0 && parsedFiles.isNotEmpty) {
      totalSize = parsedFiles.fold<int>(0, (sum, f) => sum + f.size);
    }
    if (fileCount <= 0 && parsedFiles.isNotEmpty) {
      fileCount = parsedFiles.length;
    }

    // Resolve path for Ctrl+C / Ctrl+V (where rawPath was "") or directory transfers
    if (rawPath.trim().isEmpty && !json.containsKey('is_clipboard')) {
      if (infoStr.isNotEmpty || parsedFiles.isNotEmpty) {
        isClipboard = true;
      }
    }
    if (resolvedPath.trim().isEmpty && parsedFiles.isNotEmpty) {
      resolvedPath = parsedFiles.first.name;
    } else if (!isFile &&
        !isClipboard &&
        resolvedPath.trim().isNotEmpty &&
        parsedFiles.isNotEmpty &&
        parsedFiles.first.name.isNotEmpty) {
      final normPath =
          resolvedPath.trim().replaceAll(r'\', '/').replaceAll(RegExp(r'/+$'), '');
      final normFirst = parsedFiles.first.name
          .trim()
          .replaceAll(r'\', '/')
          .replaceAll(RegExp(r'^/+'), '');
      if (normFirst.isNotEmpty &&
          !normFirst.contains(':') &&
          !normPath.toLowerCase().endsWith('/${normFirst.toLowerCase()}') &&
          normPath.toLowerCase() != normFirst.toLowerCase()) {
        resolvedPath = '$normPath/$normFirst';
      }
    }

    final parsedType = json['type'] is int
        ? json['type'] as int
        : int.tryParse(json['type']?.toString() ?? '1') ?? 1;

    return FileTransferModel(
      id: json['id'] as int? ?? 0,
      deviceCode: json['device_code']?.toString() ?? '',
      toHostname: json['to_hostname']?.toString() ?? '',
      peerId: json['peer_id']?.toString() ?? '',
      peerName: peerName,
      peerIp: peerIp,
      path: resolvedPath.trim(),
      rawPath: rawPath.trim(),
      type: parsedType,
      createdAt: json['created_at']?.toString() ?? '',
      uuid: json['uuid']?.toString() ?? '',
      isClipboard: isClipboard,
      fileCount: fileCount,
      totalSize: totalSize,
      files: parsedFiles,
    );
  }

  String get primaryFileName {
    if (path.isNotEmpty) {
      final clean = path.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
      if (clean.isEmpty) return path;
      final parts = clean.split('/');
      return parts.isNotEmpty && parts.last.isNotEmpty ? parts.last : clean;
    }
    if (files.isNotEmpty && files.first.baseName != '—') {
      return files.first.baseName;
    }
    if (isClipboard) {
      return fileCount > 0
          ? '$fileCount tệp qua Clipboard'
          : 'Tệp sao chép qua Clipboard';
    }
    return '—';
  }

  String get fileName {
    final base = primaryFileName;
    if (base == '—') return '—';
    final extraCount = (fileCount > files.length ? fileCount : files.length) - 1;
    if (extraCount > 0 && path.isNotEmpty) {
      return '$base (+$extraCount tệp khác)';
    }
    return base;
  }

  String get directoryPath {
    if (path.isEmpty) {
      return isClipboard ? 'Sao chép nhanh (Ctrl+C / Ctrl+V)' : '—';
    }
    final normalized = path.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
    final lastSlash = normalized.lastIndexOf('/');
    if (lastSlash > 0) {
      return normalized.substring(0, lastSlash);
    }
    return isClipboard ? 'Sao chép nhanh (Ctrl+C / Ctrl+V)' : '/';
  }

  String get formattedTotalSize => formatBytes(totalSize);

  String get transferMethodLabel =>
      isClipboard ? 'Ctrl+C / Ctrl+V (Clipboard)' : 'Trình quản lý tệp';

  String get directionTitle =>
      type == 1 ? 'Gửi lên máy đích (Upload)' : 'Tải về từ máy đích (Download)';

  String get friendlySummary {
    final fromLabel = peerName.isNotEmpty ? '$peerId ($peerName)' : peerId;
    final toLabel = toHostname.isNotEmpty
        ? (deviceCode.isNotEmpty ? '$toHostname ($deviceCode)' : toHostname)
        : deviceCode;
    return '$fromLabel → $toLabel';
  }
}

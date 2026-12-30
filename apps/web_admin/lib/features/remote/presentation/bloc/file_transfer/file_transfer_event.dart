import 'dart:typed_data';
import 'package:equatable/equatable.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/protocol/bvdkkh_remote_protocol.dart';
import '../../../data/services/file_transfer_service.dart';

abstract class FileTransferEvent extends Equatable {
  const FileTransferEvent();

  @override
  List<Object?> get props => [];
}

class FileTransferLoadDir extends FileTransferEvent {
  final String path;
  const FileTransferLoadDir(this.path);

  @override
  List<Object?> get props => [path];
}

class FileTransferRefresh extends FileTransferEvent {
  const FileTransferRefresh();
}

class FileTransferNavigateUp extends FileTransferEvent {
  const FileTransferNavigateUp();
}

class FileTransferDownloadFile extends FileTransferEvent {
  final BvdkkhFileEntry entry;
  const FileTransferDownloadFile(this.entry);

  @override
  List<Object?> get props => [entry];
}

class FileTransferUploadFile extends FileTransferEvent {
  final String filename;
  final Uint8List bytes;
  const FileTransferUploadFile({required this.filename, required this.bytes});

  @override
  List<Object?> get props => [filename, bytes.length];
}

class FileTransferCreateDir extends FileTransferEvent {
  final String name;
  const FileTransferCreateDir(this.name);

  @override
  List<Object?> get props => [name];
}

class FileTransferDeleteEntry extends FileTransferEvent {
  final BvdkkhFileEntry entry;
  const FileTransferDeleteEntry(this.entry);

  @override
  List<Object?> get props => [entry];
}

class FileTransferRenameEntry extends FileTransferEvent {
  final BvdkkhFileEntry entry;
  final String newName;
  const FileTransferRenameEntry({required this.entry, required this.newName});

  @override
  List<Object?> get props => [entry, newName];
}

class FileTransferProgressUpdated extends FileTransferEvent {
  final FileTransferProgress progress;
  const FileTransferProgressUpdated(this.progress);

  @override
  List<Object?> get props => [progress];
}

class FileTransferSearchFilter extends FileTransferEvent {
  final String query;
  const FileTransferSearchFilter(this.query);

  @override
  List<Object?> get props => [query];
}

import 'package:material_ui/material_ui.dart';
import '../../presentation/bloc/remote_session_bloc.dart';
import '../services/file_transfer_service.dart';

class FloatingSessionModel {
  final String sessionId;
  final String peerId;
  String hostname;
  String? liveHostname;
  Offset position;
  Size size;
  bool isMinimized;
  bool isMaximized;
  int zIndex;
  final RemoteSessionBloc bloc;
  FileTransferService? fileTransferService;

  FloatingSessionModel({
    required this.sessionId,
    required this.peerId,
    required this.hostname,
    this.liveHostname,
    required this.position,
    required this.size,
    required this.bloc,
    this.isMinimized = false,
    this.isMaximized = false,
    this.zIndex = 0,
    this.fileTransferService,
  });

  String get displayName {
    if (liveHostname != null && liveHostname!.isNotEmpty) {
      return liveHostname!;
    }
    if (hostname.isNotEmpty) {
      return hostname;
    }
    return 'Thiết bị ($peerId)';
  }
}

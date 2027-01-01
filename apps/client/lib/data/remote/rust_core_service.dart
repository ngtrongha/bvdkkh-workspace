import 'dart:typed_data';

import '../../core/config/app_build_info.dart';

class LanHttpResult {
  const LanHttpResult({required this.statusCode, required this.body});

  final int statusCode;
  final String body;
}

class RemoteStatusSnapshot {
  const RemoteStatusSnapshot({
    required this.protocolVersion,
    required this.deviceCode,
    required this.connected,
    required this.connecting,
    this.activeTarget,
    this.peerHostname,
    required this.frameSeq,
    required this.width,
    required this.height,
    required this.fps,
    this.rttMs,
    this.lastError,
    this.supportedCodecs = const [],
    this.hwCodecs = const [],
    this.peerCodecs = const [],
    this.activeCodec,
    this.codecHw = false,
  });

  final String protocolVersion;
  final String deviceCode;
  final bool connected;
  final bool connecting;
  final String? activeTarget;
  final String? peerHostname;
  final int frameSeq;
  final int width;
  final int height;
  final double fps;
  final int? rttMs;
  final String? lastError;
  final List<String> supportedCodecs;
  final List<String> hwCodecs;
  final List<String> peerCodecs;
  final String? activeCodec;
  final bool codecHw;
}

class RemoteFrameSnapshot {
  const RemoteFrameSnapshot({
    required this.frameSeq,
    required this.width,
    required this.height,
    required this.rgba,
  });

  final int frameSeq;
  final int width;
  final int height;
  final Uint8List rgba;
}

class RemoteEventSnapshot {
  const RemoteEventSnapshot({
    required this.target,
    required this.kind,
    required this.dataJson,
  });

  final String target;
  final String kind;
  final String dataJson;
}

/// Unified contract mirroring `crates/client_core/src/api/`.
abstract interface class RustCoreService {
  String ping();

  String normalizeVietnameseForSearch(String input);

  Future<String> hashFileSha256(String filePath);

  Future<LanHttpResult> lanHttpRequest({
    required String method,
    required String url,
    String? bearerToken,
    String? bodyJson,
    Uint8List? pinnedCaPem,
  });

  bool verifyEd25519Signature({
    required String publicKeyB64,
    required List<int> message,
    required String signatureB64,
  });

  Future<LanHttpResult> lanHttpUploadFile({
    required String method,
    required String url,
    required String filePath,
    required String contentType,
    String? bearerToken,
    Uint8List? pinnedCaPem,
  });

  Future<int> lanHttpDownloadFile({
    required String url,
    required String destPath,
    String? bearerToken,
    Uint8List? pinnedCaPem,
  });

  Stream<String> connectWsStream({
    required String wsUrl,
    required String bearerToken,
    Uint8List? pinnedCaPem,
  });

  Future<void> wsSendEvent(String eventJson);

  Future<void> wsUpdateToken(String bearerToken);

  Future<void> wsDisconnect();

  // --- Remote Desktop & Host IPC ---

  void remoteInit({
    required String deviceCode,
    required String relayWsUrl,
    required String apiInternalUrl,
    required String apiAuthToken,
  });

  void remoteConnect({
    required String target,
    String? sessionToken,
    String? password,
    String? sessionId,
    String? viewerName,
    String? signalWsUrl,
    String? relayWsUrl,
    String? mode,
    bool stopOthers = false,
  });

  void remoteDisconnect({String? target});

  void remoteDisconnectAll();

  RemoteStatusSnapshot remoteStatus({String? target});

  RemoteFrameSnapshot? remotePollFrame({String? target});

  List<RemoteEventSnapshot> remotePollEvents();

  void remoteSendInputJson({String? target, required String inputJson});

  void remoteSendControlJson({String? target, required String controlJson});

  void remoteSetAudioMuted({String? target, required bool muted});

  int remoteListDir({
    String? target,
    required String path,
    bool includeHidden = false,
  });

  int remoteUploadFile({
    String? target,
    required String localPath,
    required String remoteDir,
  });

  int remoteDownloadFile({
    String? target,
    required String remotePath,
    required String localPath,
  });

  int remoteDeletePath({String? target, required String remotePath});

  int remoteMkdir({String? target, required String remotePath});

  void remoteCancelTransfer({String? target, required int transferId});

  int remoteSendWol({required List<String> macs, String? subnet});

  String remoteScanLanPeersJson({int timeoutMs = 800});

  String hostIpcCommand({String? dataDir, required String reqJson});

  String hostIpcSignDeviceBinding({
    String? dataDir,
    required String userId,
    required String clientDeviceId,
    required String nonce,
  });
}

/// Pure-Dart fallback adapter used in headless unit/widget tests
/// or if native `client_core.dll` is unavailable.
base class DartFallbackRustCoreService implements RustCoreService {
  const DartFallbackRustCoreService();

  static const Map<String, String> _vietnameseMap = {
    'à': 'a', 'á': 'a', 'ạ': 'a', 'ả': 'a', 'ã': 'a',
    'â': 'a', 'ầ': 'a', 'ấ': 'a', 'ậ': 'a', 'ẩ': 'a', 'ẫ': 'a',
    'ă': 'a', 'ằ': 'a', 'ắ': 'a', 'ặ': 'a', 'ẳ': 'a', 'ẵ': 'a',
    'è': 'e', 'é': 'e', 'ẹ': 'e', 'ẻ': 'e', 'ẽ': 'e',
    'ê': 'e', 'ề': 'e', 'ế': 'e', 'ệ': 'e', 'ể': 'e', 'ễ': 'e',
    'ì': 'i', 'í': 'i', 'ị': 'i', 'ỉ': 'i', 'ĩ': 'i',
    'ò': 'o', 'ó': 'o', 'ọ': 'o', 'ỏ': 'o', 'õ': 'o',
    'ô': 'o', 'ồ': 'o', 'ố': 'o', 'ộ': 'o', 'ổ': 'o', 'ỗ': 'o',
    'ơ': 'o', 'ờ': 'o', 'ớ': 'o', 'ợ': 'o', 'ở': 'o', 'ỡ': 'o',
    'ù': 'u', 'ú': 'u', 'ụ': 'u', 'ủ': 'u', 'ũ': 'u',
    'ư': 'u', 'ừ': 'u', 'ứ': 'u', 'ự': 'u', 'ử': 'u', 'ữ': 'u',
    'ỳ': 'y', 'ý': 'y', 'ỵ': 'y', 'ỷ': 'y', 'ỹ': 'y',
    'đ': 'd',
  };

  @override
  String ping() => 'bvdkkh_client_core_fallback/${AppBuildInfo.version}';

  @override
  String normalizeVietnameseForSearch(String input) {
    final buffer = StringBuffer();
    var prevSpace = true;

    for (final rune in input.toLowerCase().runes) {
      final ch = String.fromCharCode(rune);
      if (rune >= 0x0300 && rune <= 0x036F) {
        continue;
      }
      final mapped = _vietnameseMap[ch] ?? ch;
      final isAsciiAlphaNum =
          (mapped.codeUnitAt(0) >= 97 && mapped.codeUnitAt(0) <= 122) ||
          (mapped.codeUnitAt(0) >= 48 && mapped.codeUnitAt(0) <= 57);
      if (mapped.length == 1 && isAsciiAlphaNum) {
        buffer.write(mapped);
        prevSpace = false;
      } else if (!prevSpace) {
        buffer.write(' ');
        prevSpace = true;
      }
    }

    return buffer.toString().trim();
  }

  @override
  Future<String> hashFileSha256(String filePath) async =>
      throw UnsupportedError('hashFileSha256 requires native Rust client_core');

  @override
  Future<LanHttpResult> lanHttpRequest({
    required String method,
    required String url,
    String? bearerToken,
    String? bodyJson,
    Uint8List? pinnedCaPem,
  }) async =>
      throw UnsupportedError('lanHttpRequest requires native Rust client_core');

  @override
  bool verifyEd25519Signature({
    required String publicKeyB64,
    required List<int> message,
    required String signatureB64,
  }) => false;

  @override
  Future<LanHttpResult> lanHttpUploadFile({
    required String method,
    required String url,
    required String filePath,
    required String contentType,
    String? bearerToken,
    Uint8List? pinnedCaPem,
  }) async => throw UnsupportedError(
    'lanHttpUploadFile requires native Rust client_core',
  );

  @override
  Future<int> lanHttpDownloadFile({
    required String url,
    required String destPath,
    String? bearerToken,
    Uint8List? pinnedCaPem,
  }) async => throw UnsupportedError(
    'lanHttpDownloadFile requires native Rust client_core',
  );

  @override
  Stream<String> connectWsStream({
    required String wsUrl,
    required String bearerToken,
    Uint8List? pinnedCaPem,
  }) => const Stream.empty();

  @override
  Future<void> wsSendEvent(String eventJson) async {}

  @override
  Future<void> wsUpdateToken(String bearerToken) async {}

  @override
  Future<void> wsDisconnect() async {}

  @override
  void remoteInit({
    required String deviceCode,
    required String relayWsUrl,
    required String apiInternalUrl,
    required String apiAuthToken,
  }) {}

  @override
  void remoteConnect({
    required String target,
    String? sessionToken,
    String? password,
    String? sessionId,
    String? viewerName,
    String? signalWsUrl,
    String? relayWsUrl,
    String? mode,
    bool stopOthers = false,
  }) =>
      throw UnsupportedError('remoteConnect requires native Rust client_core');

  @override
  void remoteDisconnect({String? target}) {}

  @override
  void remoteDisconnectAll() {}

  @override
  RemoteStatusSnapshot remoteStatus({String? target}) => RemoteStatusSnapshot(
    protocolVersion: 'v2-fallback',
    deviceCode: '',
    connected: false,
    connecting: false,
    activeTarget: target,
    frameSeq: 0,
    width: 0,
    height: 0,
    fps: 0,
  );

  @override
  RemoteFrameSnapshot? remotePollFrame({String? target}) => null;

  @override
  List<RemoteEventSnapshot> remotePollEvents() => const [];

  @override
  void remoteSendInputJson({String? target, required String inputJson}) {}

  @override
  void remoteSendControlJson({String? target, required String controlJson}) {}

  @override
  void remoteSetAudioMuted({String? target, required bool muted}) {}

  @override
  int remoteListDir({
    String? target,
    required String path,
    bool includeHidden = false,
  }) => 0;

  @override
  int remoteUploadFile({
    String? target,
    required String localPath,
    required String remoteDir,
  }) => 0;

  @override
  int remoteDownloadFile({
    String? target,
    required String remotePath,
    required String localPath,
  }) => 0;

  @override
  int remoteDeletePath({String? target, required String remotePath}) => 0;

  @override
  int remoteMkdir({String? target, required String remotePath}) => 0;

  @override
  void remoteCancelTransfer({String? target, required int transferId}) {}

  @override
  int remoteSendWol({required List<String> macs, String? subnet}) => 0;

  @override
  String remoteScanLanPeersJson({int timeoutMs = 800}) => '[]';

  @override
  String hostIpcCommand({String? dataDir, required String reqJson}) =>
      '{"ok":false,"message":"native IPC unavailable"}';

  @override
  String hostIpcSignDeviceBinding({
    String? dataDir,
    required String userId,
    required String clientDeviceId,
    required String nonce,
  }) => throw UnsupportedError(
    'hostIpcSignDeviceBinding requires native Rust client_core',
  );
}

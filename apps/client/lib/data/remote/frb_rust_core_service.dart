import 'dart:typed_data';

import 'frb/api.dart' as frb_api;
import 'frb/api/remote.dart' as frb_remote;
import 'frb/frb_generated.dart';
import 'rust_core_service.dart';

/// Real native Rust FFI implementation powered by `flutter_rust_bridge` v2.13.0.
final class FrbRustCoreService implements RustCoreService {
  const FrbRustCoreService();

  static Future<RustCoreService> initializeOrFallback() async {
    try {
      await RustLib.init();
      return const FrbRustCoreService();
    } catch (_) {
      return const DartFallbackRustCoreService();
    }
  }

  @override
  String ping() => frb_api.pingRustCore();

  @override
  String normalizeVietnameseForSearch(String input) =>
      frb_api.normalizeVietnameseForSearch(text: input);

  @override
  Future<String> hashFileSha256(String filePath) =>
      frb_api.hashFileSha256(path: filePath);

  @override
  Future<LanHttpResult> lanHttpRequest({
    required String method,
    required String url,
    String? bearerToken,
    String? bodyJson,
    Uint8List? pinnedCaPem,
  }) async {
    final resp = await frb_api.lanHttpRequest(
      method: method,
      url: url,
      bearerToken: bearerToken,
      bodyJson: bodyJson,
      pinnedCaPem: pinnedCaPem,
    );
    return LanHttpResult(statusCode: resp.statusCode, body: resp.body);
  }

  @override
  bool verifyEd25519Signature({
    required String publicKeyB64,
    required List<int> message,
    required String signatureB64,
  }) => frb_api.verifyEd25519Signature(
    publicKeyB64: publicKeyB64,
    message: message,
    signatureB64: signatureB64,
  );

  @override
  Future<LanHttpResult> lanHttpUploadFile({
    required String method,
    required String url,
    required String filePath,
    required String contentType,
    String? bearerToken,
    Uint8List? pinnedCaPem,
  }) async {
    final resp = await frb_api.lanHttpUploadFile(
      method: method,
      url: url,
      filePath: filePath,
      contentType: contentType,
      bearerToken: bearerToken,
      pinnedCaPem: pinnedCaPem,
    );
    return LanHttpResult(statusCode: resp.statusCode, body: resp.body);
  }

  @override
  Future<int> lanHttpDownloadFile({
    required String url,
    required String destPath,
    String? bearerToken,
    Uint8List? pinnedCaPem,
  }) => frb_api.lanHttpDownloadFile(
    url: url,
    destPath: destPath,
    bearerToken: bearerToken,
    pinnedCaPem: pinnedCaPem,
  );

  @override
  Stream<String> connectWsStream({
    required String wsUrl,
    required String bearerToken,
    Uint8List? pinnedCaPem,
  }) => frb_api.connectWsStream(
    wsUrl: wsUrl,
    bearerToken: bearerToken,
    pinnedCaPem: pinnedCaPem,
  );

  @override
  Future<void> wsSendEvent(String eventJson) =>
      frb_api.wsSendEvent(eventJson: eventJson);

  @override
  Future<void> wsUpdateToken(String bearerToken) =>
      frb_api.wsUpdateToken(bearerToken: bearerToken);

  @override
  Future<void> wsDisconnect() => frb_api.wsDisconnect();

  @override
  void remoteInit({
    required String deviceCode,
    required String relayWsUrl,
    required String apiInternalUrl,
    required String apiAuthToken,
  }) => frb_remote.remoteInit(
    config: frb_remote.RemoteClientConfigDto(
      deviceCode: deviceCode,
      relayWsUrl: relayWsUrl,
      apiInternalUrl: apiInternalUrl,
      apiAuthToken: apiAuthToken,
    ),
  );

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
  }) => frb_remote.remoteConnect(
    target: target,
    sessionToken: sessionToken,
    password: password,
    sessionId: sessionId,
    viewerName: viewerName,
    signalWsUrl: signalWsUrl,
    relayWsUrl: relayWsUrl,
    mode: mode,
    stopOthers: stopOthers,
  );

  @override
  void remoteDisconnect({String? target}) =>
      frb_remote.remoteDisconnect(target: target);

  @override
  void remoteDisconnectAll() => frb_remote.remoteDisconnectAll();

  @override
  RemoteStatusSnapshot remoteStatus({String? target}) {
    final s = frb_remote.remoteStatus(target: target);
    return RemoteStatusSnapshot(
      protocolVersion: s.protocolVersion,
      deviceCode: s.deviceCode,
      connected: s.connected,
      connecting: s.connecting,
      activeTarget: s.activeTarget,
      peerHostname: s.peerHostname,
      frameSeq: s.frameSeq.toInt(),
      width: s.width,
      height: s.height,
      fps: s.fps,
      rttMs: s.rttMs,
      lastError: s.lastError,
      supportedCodecs: s.supportedCodecs,
      hwCodecs: s.hwCodecs,
      peerCodecs: s.peerCodecs,
      activeCodec: s.activeCodec,
      codecHw: s.codecHw,
    );
  }

  @override
  RemoteFrameSnapshot? remotePollFrame({String? target}) {
    final f = frb_remote.remotePollFrame(target: target);
    if (f == null) return null;
    return RemoteFrameSnapshot(
      frameSeq: f.frameSeq.toInt(),
      width: f.width,
      height: f.height,
      rgba: f.rgba,
    );
  }

  @override
  List<RemoteEventSnapshot> remotePollEvents() => frb_remote
      .remotePollEvents()
      .map(
        (e) => RemoteEventSnapshot(
          target: e.target,
          kind: e.kind,
          dataJson: e.dataJson,
        ),
      )
      .toList();

  @override
  void remoteSendInputJson({String? target, required String inputJson}) =>
      frb_remote.remoteSendInputJson(target: target, inputJson: inputJson);

  @override
  void remoteSendControlJson({String? target, required String controlJson}) =>
      frb_remote.remoteSendControlJson(
        target: target,
        controlJson: controlJson,
      );

  @override
  void remoteSetAudioMuted({String? target, required bool muted}) =>
      frb_remote.remoteSetAudioMuted(target: target, muted: muted);

  @override
  int remoteListDir({
    String? target,
    required String path,
    bool includeHidden = false,
  }) => frb_remote.remoteListDir(
    target: target,
    path: path,
    includeHidden: includeHidden,
  );

  @override
  int remoteUploadFile({
    String? target,
    required String localPath,
    required String remoteDir,
  }) => frb_remote.remoteUploadFile(
    target: target,
    localPath: localPath,
    remoteDir: remoteDir,
  );

  @override
  int remoteDownloadFile({
    String? target,
    required String remotePath,
    required String localPath,
  }) => frb_remote.remoteDownloadFile(
    target: target,
    remotePath: remotePath,
    localPath: localPath,
  );

  @override
  int remoteDeletePath({String? target, required String remotePath}) =>
      frb_remote.remoteDeletePath(target: target, remotePath: remotePath);

  @override
  int remoteMkdir({String? target, required String remotePath}) =>
      frb_remote.remoteMkdir(target: target, remotePath: remotePath);

  @override
  void remoteCancelTransfer({String? target, required int transferId}) =>
      frb_remote.remoteCancelTransfer(target: target, transferId: transferId);

  @override
  int remoteSendWol({required List<String> macs, String? subnet}) =>
      frb_remote.remoteSendWol(macs: macs, subnet: subnet);

  @override
  String remoteScanLanPeersJson({int timeoutMs = 800}) =>
      frb_remote.remoteScanLanPeersJson(timeoutMs: timeoutMs);

  @override
  String hostIpcCommand({String? dataDir, required String reqJson}) =>
      frb_remote.hostIpcCommand(dataDir: dataDir, reqJson: reqJson);

  @override
  String hostIpcSignDeviceBinding({
    String? dataDir,
    required String userId,
    required String clientDeviceId,
    required String nonce,
  }) => frb_remote.hostIpcSignDeviceBinding(
    dataDir: dataDir,
    userId: userId,
    clientDeviceId: clientDeviceId,
    nonce: nonce,
  );
}

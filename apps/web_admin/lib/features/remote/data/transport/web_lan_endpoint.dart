// Copyright (c) 2026 BVDKKH Workspace. All rights reserved.
// Air-Gapped LAN-only WebSocket endpoint helpers.

import '../../../../core/network/api_endpoint_interceptor.dart';

Uri? webLanSocketUri(
  Uri page,
  String path, {
  String lanOrigin = const String.fromEnvironment(
    'WEB_CLIENT_LAN_ORIGIN',
    defaultValue: '',
  ),
}) {
  final raw = lanOrigin.trim().isNotEmpty ? lanOrigin.trim() : internalApiOrigin;
  final lan = Uri.tryParse(raw);
  if (lan == null ||
      lan.scheme != 'https' ||
      lan.host.isEmpty ||
      lan.userInfo.isNotEmpty ||
      lan.hasQuery ||
      lan.hasFragment ||
      (lan.path.isNotEmpty && lan.path != '/') ||
      !isHospitalApi(lan)) {
    return null;
  }
  return Uri(
    scheme: 'wss',
    host: lan.host,
    port: lan.hasPort ? lan.port : null,
    path: path,
  );
}

bool isTrustedLanRelay(
  Uri page,
  String relay, {
  String lanOrigin = const String.fromEnvironment(
    'WEB_CLIENT_LAN_ORIGIN',
    defaultValue: '',
  ),
}) {
  final parsedLan = lanOrigin.isNotEmpty ? Uri.tryParse(lanOrigin) : null;
  final trusted = isHospitalApi(page) ||
      (page.scheme == 'https' &&
          parsedLan != null &&
          parsedLan.hasScheme &&
          parsedLan.hasAuthority &&
          page.origin == parsedLan.origin);
  if (!trusted) return false;
  final target = Uri.tryParse(relay);
  return target != null &&
      target.scheme == (page.scheme == 'https' ? 'wss' : 'ws') &&
      target.host == page.host &&
      (target.hasPort ? target.port : (target.scheme == 'wss' ? 443 : 80)) ==
          page.port &&
      (target.path == '/ws/relay' ||
          target.path == '/ws/bvdkkh/relay' ||
          target.path == '/ws/bvdkkh/signal');
}

Future<T> openWithLanFallback<T>(
  Uri? lan,
  String fallback,
  Future<T> Function(String, Duration?) open,
) async {
  if (lan != null) {
    try {
      return await open(lan.toString(), const Duration(seconds: 2));
    } on Exception {
      // Only the WebSocket handshake has been attempted.
    }
  }
  return open(fallback, null);
}

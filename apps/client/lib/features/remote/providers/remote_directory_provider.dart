import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../auth/providers/auth_providers.dart';
import '../../chat/providers/chat_providers.dart';
import '../domain/remote_models.dart';

final class RemoteDirectoryState {
  const RemoteDirectoryState({
    this.devices = const [],
    this.query = '',
    this.onlineOnly = false,
    this.loading = false,
    this.error,
  });

  final List<ManagedDeviceItem> devices;
  final String query;
  final bool onlineOnly;
  final bool loading;
  final String? error;

  List<ManagedDeviceItem> get filtered {
    final needle = query.trim().toLowerCase();
    return devices.where((d) {
      if (onlineOnly && !d.isOnline) return false;
      if (needle.isEmpty) return true;
      return d.deviceCode.toLowerCase().contains(needle) ||
          d.hostname.toLowerCase().contains(needle) ||
          d.note.toLowerCase().contains(needle) ||
          d.ipAddress.toLowerCase().contains(needle) ||
          d.username.toLowerCase().contains(needle);
    }).toList();
  }

  RemoteDirectoryState copyWith({
    List<ManagedDeviceItem>? devices,
    String? query,
    bool? onlineOnly,
    bool? loading,
    String? error,
    bool clearError = false,
  }) => RemoteDirectoryState(
    devices: devices ?? this.devices,
    query: query ?? this.query,
    onlineOnly: onlineOnly ?? this.onlineOnly,
    loading: loading ?? this.loading,
    error: clearError ? null : (error ?? this.error),
  );
}

/// Replaces legacy `DirectoryBloc` with a Riverpod 3 `Notifier`.
class RemoteDirectoryController extends Notifier<RemoteDirectoryState> {
  @override
  RemoteDirectoryState build() => const RemoteDirectoryState();

  void setQuery(String query) {
    state = state.copyWith(query: query);
  }

  void setOnlineOnly(bool value) {
    state = state.copyWith(onlineOnly: value);
  }

  Future<void> refreshDevices() async {
    final auth = ref.read(authControllerProvider);
    final token = auth.accessToken;
    if (token == null || token.isEmpty) return;

    state = state.copyWith(loading: true, clearError: true);
    try {
      final prefs = ref.read(appPreferencesProvider);
      final raw = await ref
          .read(hospitalApiClientProvider)
          .listManagedDevices(
            baseUrl: prefs.lanServerUrl,
            accessToken: token,
          );
      if (!ref.mounted) return;
      state = state.copyWith(
        devices: raw.map(ManagedDeviceItem.fromJson).toList(),
        loading: false,
      );
    } catch (err) {
      if (!ref.mounted) return;
      state = state.copyWith(loading: false, error: err.toString());
    }
  }

  Future<List<ManagedDeviceItem>> scanLanPeers({int timeoutMs = 800}) async {
    final raw = ref
        .read(rustCoreServiceProvider)
        .remoteScanLanPeersJson(timeoutMs: timeoutMs);
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(
          (m) => ManagedDeviceItem(
            deviceCode: m['device_code'] as String? ?? '',
            hostname: m['hostname'] as String? ?? '',
            ipAddress: m['ip'] as String? ?? '',
            agentVersion: m['version'] as String? ?? '',
            isOnline: true,
          ),
        )
        .toList();
  }

  int sendWol(List<String> macs, {String? subnet}) =>
      ref.read(rustCoreServiceProvider).remoteSendWol(macs: macs, subnet: subnet);
}

final remoteDirectoryProvider =
    NotifierProvider<RemoteDirectoryController, RemoteDirectoryState>(
      RemoteDirectoryController.new,
    );

import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../auth/providers/auth_providers.dart';
import '../../chat/providers/chat_providers.dart';
import '../domain/remote_models.dart';
import 'remote_session_provider.dart';

final class SupportTicketState {
  const SupportTicketState({
    this.tickets = const [],
    this.submitting = false,
    this.loading = false,
    this.error,
  });

  final List<SupportTicketItem> tickets;
  final bool submitting;
  final bool loading;
  final String? error;

  SupportTicketState copyWith({
    List<SupportTicketItem>? tickets,
    bool? submitting,
    bool? loading,
    String? error,
    bool clearError = false,
  }) => SupportTicketState(
    tickets: tickets ?? this.tickets,
    submitting: submitting ?? this.submitting,
    loading: loading ?? this.loading,
    error: clearError ? null : (error ?? this.error),
  );
}

class SupportTicketController extends Notifier<SupportTicketState> {
  @override
  SupportTicketState build() => const SupportTicketState();

  /// Reads local `device_code` from `workspace-host` IPC if available.
  String resolveLocalDeviceCode() {
    final bound = ref.read(boundDeviceCodeProvider);
    if (bound != null && bound.trim().isNotEmpty) return bound.trim();
    try {
      final raw = ref
          .read(rustCoreServiceProvider)
          .hostIpcCommand(reqJson: '{"cmd":"status","payload":{}}');
      final map = jsonDecode(raw);
      if (map is Map<String, dynamic>) {
        final direct = map['device_code'];
        if (direct is String && direct.trim().isNotEmpty) {
          return direct.trim();
        }
        final status = map['status'];
        if (status is Map<String, dynamic>) {
          final nested = status['device_code'];
          if (nested is String && nested.trim().isNotEmpty) {
            return nested.trim();
          }
        }
      }
    } catch (_) {}
    return 'WORKSTATION-LOCAL';
  }

  Future<bool> submitTicket({
    required String deviceCode,
    required String description,
    String category = 'general',
    String priority = 'normal',
    String contactPhone = '',
  }) async {
    if (description.trim().isEmpty) {
      state = state.copyWith(error: 'Vui lòng mô tả sự cố cần hỗ trợ.');
      return false;
    }
    state = state.copyWith(submitting: true, clearError: true);
    try {
      final auth = ref.read(authControllerProvider);
      final prefs = ref.read(appPreferencesProvider);
      await ref
          .read(hospitalApiClientProvider)
          .submitSupportTicket(
            baseUrl: prefs.lanServerUrl,
            accessToken: auth.accessToken,
            deviceCode: deviceCode.trim().isEmpty
                ? resolveLocalDeviceCode()
                : deviceCode.trim(),
            hostname: '',
            category: category,
            priority: priority,
            description: description.trim(),
            contactPhone: contactPhone.trim(),
          );
      if (!ref.mounted) return false;
      state = state.copyWith(submitting: false);
      return true;
    } catch (err) {
      if (!ref.mounted) return false;
      state = state.copyWith(submitting: false, error: err.toString());
      return false;
    }
  }

  Future<void> refreshTickets() async {
    final auth = ref.read(authControllerProvider);
    final token = auth.accessToken;
    if (token == null || token.isEmpty) return;
    state = state.copyWith(loading: true, clearError: true);
    try {
      final prefs = ref.read(appPreferencesProvider);
      final raw = await ref
          .read(hospitalApiClientProvider)
          .listSupportTickets(
            baseUrl: prefs.lanServerUrl,
            accessToken: token,
          );
      if (!ref.mounted) return;
      state = state.copyWith(
        tickets: raw.map(SupportTicketItem.fromJson).toList(),
        loading: false,
      );
    } catch (err) {
      if (!ref.mounted) return;
      state = state.copyWith(loading: false, error: err.toString());
    }
  }
}

final supportTicketProvider =
    NotifierProvider<SupportTicketController, SupportTicketState>(
      SupportTicketController.new,
    );

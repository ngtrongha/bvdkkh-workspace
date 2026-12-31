import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/services/app_storage_paths.dart';
import '../../../core/services/avatar_picker_service.dart';
import '../../../core/services/desktop_notification_service.dart';
import '../../../core/services/sound_alert_service.dart';
import '../../../data/remote/hospital_api_client.dart';
import '../../../data/remote/realtime_sync_service.dart';
import '../../../domain/models/staff_user.dart';
import '../../call/providers/call_providers.dart';
import '../../chat/providers/chat_providers.dart';
import '../../chat/providers/media_providers.dart';
import '../../profile/providers/avatar_providers.dart';
import '../../remote/providers/remote_session_provider.dart';
import '../../settings/providers/settings_providers.dart';
import 'package:uuid/uuid.dart';

const int _maxAvatarBytes = 2 * 1024 * 1024;
const List<String> _allowedAvatarExts = <String>['png', 'jpg', 'jpeg', 'webp'];

final class TfaLoginChallenge {
  const TfaLoginChallenge({
    required this.employeeCode,
    required this.tfaTicket,
    required this.keepSignedIn,
    required this.rememberCredentials,
    this.savedPassword = '',
  });

  final String employeeCode;
  final String tfaTicket;
  final bool keepSignedIn;
  final bool rememberCredentials;
  final String savedPassword;
}

final class TfaSetupChallenge {
  const TfaSetupChallenge({
    required this.employeeCode,
    required this.tfaSetupTicket,
    required this.tfaSecret,
    required this.tfaUrl,
    required this.keepSignedIn,
    required this.rememberCredentials,
    this.savedPassword = '',
  });

  final String employeeCode;
  final String tfaSetupTicket;
  final String tfaSecret;
  final String tfaUrl;
  final bool keepSignedIn;
  final bool rememberCredentials;
  final String savedPassword;
}

final class AuthSession {
  const AuthSession({
    required this.user,
    required this.isLocked,
    this.accessToken,
    this.isLiveServerMode = false,
    this.isSubmitting = false,
    this.errorMessage,
    this.tfaChallenge,
    this.tfaSetupChallenge,
  });

  final StaffUser? user;
  final bool isLocked;
  final String? accessToken;
  final bool isLiveServerMode;
  final bool isSubmitting;
  final String? errorMessage;
  final TfaLoginChallenge? tfaChallenge;
  final TfaSetupChallenge? tfaSetupChallenge;

  bool get isAuthenticated => user != null;
}

final initialAuthSessionProvider = Provider<AuthSession?>((ref) => null);

class AuthController extends Notifier<AuthSession> {
  String? _hydratedRestoredAccessToken;
  Completer<String?>? _refreshInFlight;
  Future<void>? _directorySyncInFlight;
  DateTime? _lastDirectorySyncAt;
  Timer? _tokenRefreshTimer;

  @override
  AuthSession build() {
    ref.onDispose(() {
      _tokenRefreshTimer?.cancel();
      _tokenRefreshTimer = null;
    });
    final initial = ref.watch(initialAuthSessionProvider);
    if (initial != null && initial.isAuthenticated) {
      if (initial.isLiveServerMode &&
          initial.accessToken != null &&
          initial.user != null &&
          _hydratedRestoredAccessToken != initial.accessToken) {
        _hydratedRestoredAccessToken = initial.accessToken;
        Future.microtask(() async {
          if (!ref.mounted) return;
          final prefs = ref.read(appPreferencesProvider);
          await _hydrateAfterLiveAuth(
            api: ref.read(hospitalApiClientProvider),
            baseUrl: prefs.lanServerUrl,
            accessToken: initial.accessToken!,
            initialUser: initial.user!,
          );
        });
      }
      return initial;
    }
    return const AuthSession(user: null, isLocked: false);
  }

  void _scheduleTokenRefresh({int ttlSeconds = 900}) {
    _tokenRefreshTimer?.cancel();
    final intervalSeconds = (ttlSeconds - 120).clamp(60, 720);
    _tokenRefreshTimer = Timer.periodic(
      Duration(seconds: intervalSeconds),
      (_) {
        if (!ref.mounted || !state.isLiveServerMode) {
          _tokenRefreshTimer?.cancel();
          _tokenRefreshTimer = null;
          return;
        }
        refreshAccessTokenSingleFlight();
      },
    );
  }

  /// Refreshes the live access token using a single-flight lock so concurrent
  /// HTTP 401 responses or WS reconnects only trigger one refresh rotation.
  Future<String?> refreshAccessTokenSingleFlight() async {
    final existing = _refreshInFlight;
    if (existing != null) {
      return existing.future;
    }
    final prefs = ref.read(appPreferencesProvider);
    final savedRefresh = prefs.savedRefreshToken;
    if (savedRefresh.isEmpty) {
      return null;
    }

    final completer = Completer<String?>();
    _refreshInFlight = completer;
    try {
      final api = ref.read(hospitalApiClientProvider);
      final tokens = await api.refreshToken(
        baseUrl: prefs.lanServerUrl,
        deviceId: prefs.getOrCreateDeviceId(),
        refreshToken: savedRefresh,
      );
      if (!ref.mounted) {
        completer.complete(null);
        return null;
      }
      final nextUser = state.user ?? _staffFromAuthPayload(tokens);
      state = AuthSession(
        user: nextUser,
        accessToken: tokens.accessToken,
        isLiveServerMode: true,
        isLocked: state.isLocked,
      );
      if (prefs.keepSignedIn) {
        await prefs.saveAuthSession(
          user: nextUser,
          isLiveServerMode: true,
          accessToken: tokens.accessToken,
          refreshToken: tokens.refreshToken,
        );
      }
      await ref.read(rustCoreServiceProvider).wsUpdateToken(tokens.accessToken);
      completer.complete(tokens.accessToken);
      return tokens.accessToken;
    } on HospitalApiException catch (err) {
      if (err.statusCode == 401 || err.statusCode == 403) {
        if (ref.mounted) {
          await signOutForShiftChange();
        }
      }
      completer.complete(null);
      return null;
    } catch (_) {
      completer.complete(null);
      return null;
    } finally {
      _refreshInFlight = null;
    }
  }

  /// Lightly refreshes departments & staff directory from the live server.
  /// Single-flight and throttled to avoid redundant bursts.
  Future<void> refreshDirectoryFromServer({bool force = false}) async {
    if (!ref.mounted || !state.isLiveServerMode) return;
    final token = state.accessToken;
    if (token == null || token.isEmpty) return;

    final inFlight = _directorySyncInFlight;
    if (inFlight != null) {
      return inFlight;
    }

    final lastAt = _lastDirectorySyncAt;
    if (!force &&
        lastAt != null &&
        DateTime.now().difference(lastAt) < const Duration(seconds: 2)) {
      return;
    }

    final future = () async {
      final prefs = ref.read(appPreferencesProvider);
      final api = ref.read(hospitalApiClientProvider);
      try {
        await ref
            .read(chatRepositoryProvider)
            .syncDirectoryFromServer(
              api: api,
              baseUrl: prefs.lanServerUrl,
              accessToken: token,
            );
      } catch (_) {
        // Keep cached directory on transient network errors.
      } finally {
        _lastDirectorySyncAt = DateTime.now();
      }
    }();

    _directorySyncInFlight = future;
    try {
      await future;
    } finally {
      if (identical(_directorySyncInFlight, future)) {
        _directorySyncInFlight = null;
      }
    }
  }

  void _wireRealtimeCallbacks(
    RealtimeSyncService sync,
    HospitalApiClient api,
    String baseUrl,
  ) {
    sync.onForceLogout = (reason) {
      if (ref.mounted) {
        signOutForShiftChange();
      }
    };
    sync.activeConversationIdProvider = () =>
        ref.mounted ? ref.read(selectedConversationIdProvider) : null;
    sync.currentUserIdProvider = () => ref.mounted ? state.user?.id : null;
    sync.onWsUnauthorizedRefresh = refreshAccessTokenSingleFlight;
    api.onTokenExpiredRefresh = refreshAccessTokenSingleFlight;
    sync.onRefreshConversationsRequested = () async {
      if (!ref.mounted) return;
      final freshToken = state.accessToken;
      if (freshToken == null || freshToken.isEmpty) return;
      await ref
          .read(chatRepositoryProvider)
          .syncAllFromServer(
            api: api,
            baseUrl: baseUrl,
            accessToken: freshToken,
            currentUserId: state.user?.id,
          );
    };
    sync.onDirectoryRefreshRequested = (reason) {
      return refreshDirectoryFromServer(force: reason != 'tab_focus');
    };
    sync.onPresenceChanged = (userId, presence) {
      if (!ref.mounted) return;
      final current = state.user;
      if (current != null && current.id == userId) {
        state = AuthSession(
          user: current.copyWith(presence: presence),
          accessToken: state.accessToken,
          isLiveServerMode: state.isLiveServerMode,
          isLocked: state.isLocked,
        );
      }
    };
    sync.onAvatarUpdated = (userId, avatarVersion) {
      if (!ref.mounted) return;
      ref.read(avatarCacheProvider.notifier).evictUser(userId);
      final current = state.user;
      if (current != null && current.id == userId) {
        state = AuthSession(
          user: current.copyWith(avatarVersion: avatarVersion),
          accessToken: state.accessToken,
          isLiveServerMode: state.isLiveServerMode,
          isLocked: state.isLocked,
        );
      }
    };
    sync.onNewMessageReceived = (message, preview) {
      if (!ref.mounted) return;
      if (message.senderId == state.user?.id) return;
      final settings = ref.read(settingsControllerProvider);
      final isMuted = ref
          .read(appPreferencesProvider)
          .isConversationMuted(message.conversationId);
      if (isMuted && !(message.isUrgent && settings.urgentBypassMute)) {
        return;
      }
      final sound = ref.read(soundAlertServiceProvider);
      final notify = ref.read(desktopNotificationServiceProvider);
      if (message.isUrgent) {
        sound.playUrgentAlert(settings);
      } else {
        sound.playMessageChime(settings);
      }
      notify.showMessageNotification(
        settings: settings,
        senderName: message.senderName,
        roomTitle: message.isUrgent ? 'Hội chẩn khẩn' : 'BVDKKH Workspace',
        preview: preview,
        isUrgent: message.isUrgent,
        conversationId: message.conversationId,
      );
    };
    sync.onCallSignal = (payload) {
      if (!ref.mounted) return;
      ref.read(callControllerProvider.notifier).handleRemoteCallSignal(payload);
    };
    sync.onUrgentMessageAcked = (messageId, userId, _) {
      if (!ref.mounted) return;
      ref.read(urgentMessageAcksProvider.notifier).recordAck(messageId, userId);
    };
  }

  StaffUser _staffFromAuthPayload(AuthTokenPayload tokens) => StaffUser(
    id: tokens.userId,
    employeeCode: tokens.employeeCode,
    fullName: tokens.fullName,
    title: tokens.title.isNotEmpty
        ? tokens.title
        : (tokens.role == UserRole.admin
              ? 'Quản trị viên CNTT'
              : 'Nhân viên bệnh viện'),
    departmentId: tokens.departmentId,
    role: tokens.role,
    presence: tokens.presence,
    positionId: tokens.positionId,
    positionCode: tokens.positionCode,
    positionName: tokens.positionName,
    positionLevel: tokens.positionLevel,
    isSuperAdmin: tokens.isSuperAdmin,
    totpEnabled: tokens.totpEnabled,
    avatarVersion: tokens.avatarVersion,
    permissions: tokens.permissions,
    effectiveVisibilityScope: tokens.effectiveVisibilityScope,
    visibleDepartmentIds: tokens.visibleDepartmentIds,
  );

  Future<void> _hydrateAfterLiveAuth({
    required HospitalApiClient api,
    required String baseUrl,
    required String accessToken,
    required StaffUser initialUser,
  }) async {
    StaffUser hydrated = initialUser;
    try {
      hydrated = await api.fetchMe(baseUrl: baseUrl, accessToken: accessToken);
    } catch (_) {}
    if (!ref.mounted) return;

    state = AuthSession(
      user: hydrated,
      accessToken: accessToken,
      isLiveServerMode: true,
      isLocked: false,
    );

    final sync = ref.read(realtimeSyncServiceProvider);
    _wireRealtimeCallbacks(sync, api, baseUrl);

    await ref
        .read(chatRepositoryProvider)
        .syncAllFromServer(
          api: api,
          baseUrl: baseUrl,
          accessToken: accessToken,
          currentUserId: hydrated.id,
        );

    try {
      await ref.read(callHistoryProvider.notifier).refreshFromServer();
    } catch (_) {}

    final prefs = ref.read(appPreferencesProvider);
    final pinnedCa = await prefs.loadPinnedCaPem();
    api.pinnedCaPem = pinnedCa;
    await sync.connect(
      baseUrl: baseUrl,
      accessToken: accessToken,
      pinnedCaPem: pinnedCa,
    );
    _scheduleTokenRefresh();
    // Best-effort Dual Principal binding: ask local workspace-host to sign challenge.
    try {
      final clientDevId = prefs.getOrCreateDeviceId();
      final nonce = const Uuid().v4();
      final signedJson = ref
          .read(rustCoreServiceProvider)
          .hostIpcSignDeviceBinding(
            userId: hydrated.id,
            clientDeviceId: clientDevId,
            nonce: nonce,
          );
      final boundResp = await api.bindDevice(
        baseUrl: baseUrl,
        accessToken: accessToken,
        signedBindingJson: signedJson,
      );
      final code = boundResp['device_code'] as String?;
      if (code != null && code.isNotEmpty && ref.mounted) {
        ref.read(boundDeviceCodeProvider.notifier).setCode(code);
      }
    } catch (_) {
      // Non-fatal on mobile or workstations without workspace-host installed.
    }
    await ref.read(desktopNotificationServiceProvider).initialize();
  }

  Future<bool> signInWithEmployeeCode({
    required String employeeCode,
    required String password,
    bool? keepSignedIn,
    bool? rememberCredentials,
  }) async {
    final code = employeeCode.trim().toUpperCase();
    if (code.isEmpty || password.length < 6) {
      state = const AuthSession(
        user: null,
        isLocked: false,
        errorMessage:
            'Vui lòng nhập Mã nhân viên và mật khẩu hợp lệ (≥ 6 ký tự).',
      );
      return false;
    }

    state = const AuthSession(user: null, isLocked: false, isSubmitting: true);

    final prefs = ref.read(appPreferencesProvider);
    final effectiveKeepSignedIn = keepSignedIn ?? prefs.keepSignedIn;
    final effectiveRemember = rememberCredentials ?? prefs.rememberCredentials;
    await prefs.setKeepSignedIn(effectiveKeepSignedIn);

    final api = ref.read(hospitalApiClientProvider);
    api.pinnedCaPem ??= await prefs.loadPinnedCaPem();
    final serverHealthy = await api.checkHealth(prefs.lanServerUrl);

    if (serverHealthy) {
      try {
        final outcome = await api.loginWithOutcome(
          baseUrl: prefs.lanServerUrl,
          employeeCode: code,
          password: password,
          deviceId: prefs.getOrCreateDeviceId(),
        );
        if (!ref.mounted) return false;
        if (outcome.requireTfaSetup) {
          state = AuthSession(
            user: null,
            isLocked: false,
            tfaSetupChallenge: TfaSetupChallenge(
              employeeCode: outcome.username ?? code,
              tfaSetupTicket: outcome.tfaSetupTicket ?? '',
              tfaSecret: outcome.tfaSecret ?? '',
              tfaUrl: outcome.tfaUrl ?? '',
              keepSignedIn: effectiveKeepSignedIn,
              rememberCredentials: effectiveRemember,
              savedPassword: password,
            ),
          );
          return false;
        }
        if (outcome.requireTfa) {
          state = AuthSession(
            user: null,
            isLocked: false,
            tfaChallenge: TfaLoginChallenge(
              employeeCode: outcome.username ?? code,
              tfaTicket: outcome.tfaTicket ?? '',
              keepSignedIn: effectiveKeepSignedIn,
              rememberCredentials: effectiveRemember,
              savedPassword: password,
            ),
          );
          return false;
        }
        final tokens = outcome.tokens!;
        _hydratedRestoredAccessToken = tokens.accessToken;
        await _hydrateAfterLiveAuth(
          api: api,
          baseUrl: prefs.lanServerUrl,
          accessToken: tokens.accessToken,
          initialUser: _staffFromAuthPayload(tokens),
        );
        if (!ref.mounted) return true;
        if (effectiveRemember) {
          await prefs.saveCredentials(employeeCode: code, password: password);
        } else {
          await prefs.clearSavedCredentials();
        }
        final activeUser = state.user;
        if (effectiveKeepSignedIn && activeUser != null) {
          await prefs.saveAuthSession(
            user: activeUser,
            isLiveServerMode: true,
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
          );
        } else {
          await prefs.clearSavedSession();
        }
        return true;
      } on HospitalApiException catch (err) {
        if (!ref.mounted) return false;
        state = AuthSession(
          user: null,
          isLocked: false,
          errorMessage: err.message,
        );
        return false;
      }
    }

    // Fail-closed: never fabricate an offline admin/staff session when the LAN server is unreachable.
    if (!ref.mounted) return false;
    state = AuthSession(
      user: null,
      isLocked: false,
      errorMessage:
          'Không thể kết nối máy chủ LAN (${prefs.lanServerUrl}). '
          'Vui lòng kiểm tra địa chỉ máy chủ hoặc kết nối mạng nội bộ.',
    );
    return false;
  }

  void cancelTfa() {
    state = const AuthSession(user: null, isLocked: false);
  }

  Future<bool> submitTfaCode(String otpCode) async {
    final challenge = state.tfaChallenge;
    if (challenge == null) return false;
    final cleanCode = otpCode.trim();
    if (cleanCode.length != 6) {
      state = AuthSession(
        user: null,
        isLocked: false,
        tfaChallenge: challenge,
        errorMessage: 'Vui lòng nhập đủ 6 chữ số OTP từ ứng dụng Authenticator.',
      );
      return false;
    }
    state = AuthSession(
      user: null,
      isLocked: false,
      isSubmitting: true,
      tfaChallenge: challenge,
    );
    final prefs = ref.read(appPreferencesProvider);
    final api = ref.read(hospitalApiClientProvider);
    try {
      final outcome = await api.loginWithOutcome(
        baseUrl: prefs.lanServerUrl,
        employeeCode: challenge.employeeCode,
        password: '',
        totpCode: cleanCode,
        tfaTicket: challenge.tfaTicket,
        deviceId: prefs.getOrCreateDeviceId(),
      );
      final tokens = outcome.tokens;
      if (tokens == null) {
        throw const HospitalApiException(401, 'Xác thực 2FA thất bại');
      }
      if (!ref.mounted) return false;
      _hydratedRestoredAccessToken = tokens.accessToken;
      await _hydrateAfterLiveAuth(
        api: api,
        baseUrl: prefs.lanServerUrl,
        accessToken: tokens.accessToken,
        initialUser: _staffFromAuthPayload(tokens),
      );
      if (!ref.mounted) return true;
      if (challenge.rememberCredentials && challenge.savedPassword.isNotEmpty) {
        await prefs.saveCredentials(
          employeeCode: challenge.employeeCode,
          password: challenge.savedPassword,
        );
      }
      final activeUser = state.user;
      if (challenge.keepSignedIn && activeUser != null) {
        await prefs.saveAuthSession(
          user: activeUser,
          isLiveServerMode: true,
          accessToken: tokens.accessToken,
          refreshToken: tokens.refreshToken,
        );
      }
      return true;
    } on HospitalApiException catch (err) {
      if (!ref.mounted) return false;
      state = AuthSession(
        user: null,
        isLocked: false,
        tfaChallenge: challenge,
        errorMessage: err.message,
      );
      return false;
    }
  }

  Future<bool> confirmTfaSetup(String otpCode) async {
    final challenge = state.tfaSetupChallenge;
    if (challenge == null) return false;
    final cleanCode = otpCode.trim();
    if (cleanCode.length != 6) {
      state = AuthSession(
        user: null,
        isLocked: false,
        tfaSetupChallenge: challenge,
        errorMessage: 'Vui lòng nhập đủ 6 chữ số OTP xác nhận kích hoạt 2FA.',
      );
      return false;
    }
    state = AuthSession(
      user: null,
      isLocked: false,
      isSubmitting: true,
      tfaSetupChallenge: challenge,
    );
    final prefs = ref.read(appPreferencesProvider);
    final api = ref.read(hospitalApiClientProvider);
    try {
      final tokens = await api.confirmTfaEnrollment(
        baseUrl: prefs.lanServerUrl,
        tfaSetupTicket: challenge.tfaSetupTicket,
        totpCode: cleanCode,
        deviceId: prefs.getOrCreateDeviceId(),
      );
      if (!ref.mounted) return false;
      _hydratedRestoredAccessToken = tokens.accessToken;
      await _hydrateAfterLiveAuth(
        api: api,
        baseUrl: prefs.lanServerUrl,
        accessToken: tokens.accessToken,
        initialUser: _staffFromAuthPayload(tokens),
      );
      if (!ref.mounted) return true;
      if (challenge.rememberCredentials && challenge.savedPassword.isNotEmpty) {
        await prefs.saveCredentials(
          employeeCode: challenge.employeeCode,
          password: challenge.savedPassword,
        );
      }
      final activeUser = state.user;
      if (challenge.keepSignedIn && activeUser != null) {
        await prefs.saveAuthSession(
          user: activeUser,
          isLiveServerMode: true,
          accessToken: tokens.accessToken,
          refreshToken: tokens.refreshToken,
        );
      }
      return true;
    } on HospitalApiException catch (err) {
      if (!ref.mounted) return false;
      state = AuthSession(
        user: null,
        isLocked: false,
        tfaSetupChallenge: challenge,
        errorMessage: err.message,
      );
      return false;
    }
  }

  Future<bool> activateProvisionedAccount({
    required String employeeCode,
    required String activationCode,
    required String newPassword,
    bool? keepSignedIn,
    bool? rememberCredentials,
  }) async {
    final code = employeeCode.trim().toUpperCase();
    if (code.isEmpty ||
        activationCode.trim().length < 6 ||
        newPassword.length < 8) {
      state = const AuthSession(
        user: null,
        isLocked: false,
        errorMessage:
            'Cần Mã nhân viên, Mã kích hoạt do CNTT cấp và mật khẩu mới (≥ 8 ký tự).',
      );
      return false;
    }

    final prefs = ref.read(appPreferencesProvider);
    final effectiveKeepSignedIn = keepSignedIn ?? prefs.keepSignedIn;
    final effectiveRemember = rememberCredentials ?? prefs.rememberCredentials;
    await prefs.setKeepSignedIn(effectiveKeepSignedIn);

    final api = ref.read(hospitalApiClientProvider);
    api.pinnedCaPem ??= await prefs.loadPinnedCaPem();
    final serverHealthy = await api.checkHealth(prefs.lanServerUrl);
    if (serverHealthy) {
      try {
        final tokens = await api.activate(
          baseUrl: prefs.lanServerUrl,
          employeeCode: code,
          activationCode: activationCode,
          newPassword: newPassword,
          deviceId: prefs.getOrCreateDeviceId(),
        );
        if (!ref.mounted) return false;
        _hydratedRestoredAccessToken = tokens.accessToken;
        await _hydrateAfterLiveAuth(
          api: api,
          baseUrl: prefs.lanServerUrl,
          accessToken: tokens.accessToken,
          initialUser: _staffFromAuthPayload(tokens),
        );
        if (!ref.mounted) return true;
        if (effectiveRemember) {
          await prefs.saveCredentials(
            employeeCode: code,
            password: newPassword,
          );
        } else {
          await prefs.clearSavedCredentials();
        }
        final activeUser = state.user;
        if (effectiveKeepSignedIn && activeUser != null) {
          await prefs.saveAuthSession(
            user: activeUser,
            isLiveServerMode: true,
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
          );
        } else {
          await prefs.clearSavedSession();
        }
        return true;
      } on HospitalApiException catch (err) {
        if (!ref.mounted) return false;
        state = AuthSession(
          user: null,
          isLocked: false,
          errorMessage: err.message,
        );
        return false;
      }
    }

    // Fail-closed: account activation requires a live LAN server.
    if (!ref.mounted) return false;
    state = AuthSession(
      user: null,
      isLocked: false,
      errorMessage:
          'Không thể kết nối máy chủ LAN (${prefs.lanServerUrl}). '
          'Vui lòng kiểm tra địa chỉ máy chủ hoặc kết nối mạng nội bộ.',
    );
    return false;
  }

  void lockWorkspace() {
    if (!state.isAuthenticated) return;
    state = AuthSession(
      user: state.user,
      accessToken: state.accessToken,
      isLiveServerMode: state.isLiveServerMode,
      isLocked: true,
    );
  }

  void unlockWorkspace() {
    if (!state.isAuthenticated) return;
    state = AuthSession(
      user: state.user,
      accessToken: state.accessToken,
      isLiveServerMode: state.isLiveServerMode,
      isLocked: false,
    );
  }

  Future<void> _syncSavedSessionUser(StaffUser updatedUser) async {
    final prefs = ref.read(appPreferencesProvider);
    if (prefs.keepSignedIn && prefs.hasSavedSession) {
      await prefs.updateSavedSessionUser(updatedUser);
    }
  }

  Future<void> updatePresence(PresenceStatus presence) async {
    final currentUser = state.user;
    if (currentUser == null) return;
    final nextUser = currentUser.copyWith(presence: presence);
    state = AuthSession(
      user: nextUser,
      accessToken: state.accessToken,
      isLiveServerMode: state.isLiveServerMode,
      isLocked: state.isLocked,
    );
    await _syncSavedSessionUser(nextUser);
    await ref
        .read(chatRepositoryProvider)
        .updateLocalUserPresence(currentUser.id, presence);

    if (state.isLiveServerMode && state.accessToken != null) {
      final prefs = ref.read(appPreferencesProvider);
      try {
        await ref
            .read(realtimeSyncServiceProvider)
            .sendPresenceUpdate(presence);
      } catch (_) {}
      try {
        await ref
            .read(hospitalApiClientProvider)
            .updateMyPresence(
              baseUrl: prefs.lanServerUrl,
              accessToken: state.accessToken!,
              presence: presence,
            );
      } catch (_) {}
    }
  }

  Future<String?> uploadMyAvatar(PickedAvatarFile file) async {
    final currentUser = state.user;
    if (currentUser == null) return 'Chưa đăng nhập.';

    final dotIdx = file.filename.lastIndexOf('.');
    final ext = dotIdx >= 0
        ? file.filename.substring(dotIdx + 1).toLowerCase()
        : '';
    if (!_allowedAvatarExts.contains(ext)) {
      return 'Chỉ hỗ trợ ảnh định dạng PNG, JPG hoặc WebP.';
    }
    if (file.bytes.isEmpty || file.bytes.length > _maxAvatarBytes) {
      return 'Dung lượng ảnh đại diện tối đa 2 MB.';
    }

    if (state.isLiveServerMode && state.accessToken != null) {
      try {
        final prefs = ref.read(appPreferencesProvider);
        final res = await ref
            .read(hospitalApiClientProvider)
            .uploadMyAvatar(
              baseUrl: prefs.lanServerUrl,
              accessToken: state.accessToken!,
              filename: file.filename,
              bytes: file.bytes,
            );
        if (!ref.mounted) return null;
        ref
            .read(avatarCacheProvider.notifier)
            .setBytes(currentUser.id, res.avatarVersion, file.bytes);
        await ref
            .read(chatRepositoryProvider)
            .updateLocalUserAvatarVersion(currentUser.id, res.avatarVersion);
        final nextUser = currentUser.copyWith(avatarVersion: res.avatarVersion);
        await _syncSavedSessionUser(nextUser);
        state = AuthSession(
          user: nextUser,
          accessToken: state.accessToken,
          isLiveServerMode: state.isLiveServerMode,
          isLocked: state.isLocked,
        );
        return null;
      } on HospitalApiException catch (err) {
        return err.message;
      }
    }

    final nextVersion = currentUser.avatarVersion + 1;
    ref
        .read(avatarCacheProvider.notifier)
        .setBytes(currentUser.id, nextVersion, file.bytes);
    await ref
        .read(chatRepositoryProvider)
        .updateLocalUserAvatarVersion(currentUser.id, nextVersion);
    if (!ref.mounted) return null;
    final nextUser = currentUser.copyWith(avatarVersion: nextVersion);
    await _syncSavedSessionUser(nextUser);
    state = AuthSession(
      user: nextUser,
      accessToken: state.accessToken,
      isLiveServerMode: state.isLiveServerMode,
      isLocked: state.isLocked,
    );
    return null;
  }

  Future<String?> deleteMyAvatar() async {
    final currentUser = state.user;
    if (currentUser == null) return 'Chưa đăng nhập.';

    if (state.isLiveServerMode && state.accessToken != null) {
      try {
        final prefs = ref.read(appPreferencesProvider);
        await ref
            .read(hospitalApiClientProvider)
            .deleteMyAvatar(
              baseUrl: prefs.lanServerUrl,
              accessToken: state.accessToken!,
            );
      } on HospitalApiException catch (err) {
        return err.message;
      }
    }

    if (!ref.mounted) return null;
    ref.read(avatarCacheProvider.notifier).evictUser(currentUser.id);
    await ref
        .read(chatRepositoryProvider)
        .updateLocalUserAvatarVersion(currentUser.id, 0);
    final nextUser = currentUser.copyWith(avatarVersion: 0);
    await _syncSavedSessionUser(nextUser);
    state = AuthSession(
      user: nextUser,
      accessToken: state.accessToken,
      isLiveServerMode: state.isLiveServerMode,
      isLocked: state.isLocked,
    );
    return null;
  }

  Future<String?> updateMyProfile({
    required String fullName,
    required String title,
  }) async {
    final currentUser = state.user;
    if (currentUser == null) return 'Chưa đăng nhập.';
    final trimmedName = fullName.trim();
    final trimmedTitle = title.trim();
    if (trimmedName.isEmpty) {
      return 'Họ và tên không được để trống.';
    }

    StaffUser nextUser = currentUser.copyWith(
      fullName: trimmedName,
      title: trimmedTitle,
    );

    if (state.isLiveServerMode && state.accessToken != null) {
      try {
        final prefs = ref.read(appPreferencesProvider);
        nextUser = await ref
            .read(hospitalApiClientProvider)
            .updateMyProfile(
              baseUrl: prefs.lanServerUrl,
              accessToken: state.accessToken!,
              fullName: trimmedName,
              title: trimmedTitle,
            );
      } on HospitalApiException catch (err) {
        return err.message;
      }
    }

    if (!ref.mounted) return null;
    await ref
        .read(chatRepositoryProvider)
        .updateLocalUserProfile(
          userId: nextUser.id,
          fullName: nextUser.fullName,
          title: nextUser.title,
        );
    await _syncSavedSessionUser(nextUser);
    state = AuthSession(
      user: nextUser,
      accessToken: state.accessToken,
      isLiveServerMode: state.isLiveServerMode,
      isLocked: state.isLocked,
    );
    return null;
  }

  Future<String?> changeMyPassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final currentUser = state.user;
    if (currentUser == null) return 'Chưa đăng nhập.';
    if (newPassword.length < 8) {
      return 'Mật khẩu mới phải có ít nhất 8 ký tự.';
    }

    final prefs = ref.read(appPreferencesProvider);
    if (state.isLiveServerMode && state.accessToken != null) {
      try {
        await ref
            .read(hospitalApiClientProvider)
            .changeMyPassword(
              baseUrl: prefs.lanServerUrl,
              accessToken: state.accessToken!,
              currentPassword: currentPassword,
              newPassword: newPassword,
            );
        if (prefs.rememberCredentials &&
            prefs.savedEmployeeCode.toUpperCase() ==
                currentUser.employeeCode.toUpperCase()) {
          await prefs.saveCredentials(
            employeeCode: currentUser.employeeCode,
            password: newPassword,
          );
        }
        return null;
      } on HospitalApiException catch (err) {
        return err.message;
      }
    }
    if (prefs.rememberCredentials &&
        prefs.savedEmployeeCode.toUpperCase() ==
            currentUser.employeeCode.toUpperCase()) {
      await prefs.saveCredentials(
        employeeCode: currentUser.employeeCode,
        password: newPassword,
      );
    }
    return null;
  }

  /// Reconnects an offline-restored session back to the live LAN server
  /// using the saved refresh token (or access token fallback).
  Future<String?> tryReconnectLiveSession() async {
    final prefs = ref.read(appPreferencesProvider);
    final api = ref.read(hospitalApiClientProvider);
    api.pinnedCaPem ??= await prefs.loadPinnedCaPem();
    final healthy = await api.checkHealth(prefs.lanServerUrl);
    if (!healthy) {
      return 'Máy chủ LAN (${prefs.lanServerUrl}) hiện chưa phản hồi.';
    }

    final savedRefresh = prefs.savedRefreshToken;
    if (savedRefresh.isNotEmpty) {
      try {
        final tokens = await api.refreshToken(
          baseUrl: prefs.lanServerUrl,
          deviceId: prefs.getOrCreateDeviceId(),
          refreshToken: savedRefresh,
        );
        if (!ref.mounted) return null;
        _hydratedRestoredAccessToken = tokens.accessToken;
        final initialUser = _staffFromAuthPayload(tokens);
        await _hydrateAfterLiveAuth(
          api: api,
          baseUrl: prefs.lanServerUrl,
          accessToken: tokens.accessToken,
          initialUser: initialUser,
        );
        if (!ref.mounted) return null;
        final activeUser = state.user ?? initialUser;
        if (prefs.keepSignedIn) {
          await prefs.saveAuthSession(
            user: activeUser,
            isLiveServerMode: true,
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
          );
        }
        return null;
      } on HospitalApiException catch (err) {
        if (err.statusCode == 401 || err.statusCode == 403) {
          return 'Phiên đăng nhập đã hết hạn. Vui lòng đăng xuất và đăng nhập lại.';
        }
      } catch (err) {
        return 'Không thể làm mới phiên đăng nhập: $err';
      }
    }

    final savedAccess = prefs.savedAccessToken;
    if (savedAccess.isNotEmpty) {
      try {
        final me = await api.fetchMe(
          baseUrl: prefs.lanServerUrl,
          accessToken: savedAccess,
        );
        if (!ref.mounted) return null;
        _hydratedRestoredAccessToken = savedAccess;
        await _hydrateAfterLiveAuth(
          api: api,
          baseUrl: prefs.lanServerUrl,
          accessToken: savedAccess,
          initialUser: me,
        );
        return null;
      } on HospitalApiException catch (err) {
        return err.message;
      }
    }

    return 'Vui lòng đăng xuất và đăng nhập lại để kết nối máy chủ LAN.';
  }

  Future<void> signOutForShiftChange() async {
    _tokenRefreshTimer?.cancel();
    _tokenRefreshTimer = null;
    final token = state.accessToken;
    final isLive = state.isLiveServerMode;
    final prefs = ref.read(appPreferencesProvider);
    ref.read(hospitalApiClientProvider).onTokenExpiredRefresh = null;
    if (isLive && token != null) {
      final boundCode = ref.read(boundDeviceCodeProvider);
      if (boundCode != null && boundCode.isNotEmpty) {
        try {
          await ref
              .read(hospitalApiClientProvider)
              .unbindDevice(
                baseUrl: prefs.lanServerUrl,
                accessToken: token,
                deviceCode: boundCode,
                clientDeviceId: prefs.getOrCreateDeviceId(),
              );
        } catch (_) {}
        ref.read(boundDeviceCodeProvider.notifier).setCode(null);
      }
      ref.read(remoteSessionProvider.notifier).disconnectAll();
      try {
        await ref
            .read(hospitalApiClientProvider)
            .logout(baseUrl: prefs.lanServerUrl, accessToken: token);
      } catch (_) {}
      await ref.read(realtimeSyncServiceProvider).disconnect();
    }
    await prefs.clearSavedSession();
    _hydratedRestoredAccessToken = null;
    ref.read(avatarCacheProvider.notifier).clearAll();
    ref.read(mediaCacheProvider.notifier).clear();
    if (prefs.wipeLocalDataOnShiftLogout) {
      await ref.read(chatRepositoryProvider).wipeForShiftLogout();
      await AppStoragePaths.clearCacheFiles();
    } else {
      await prefs.setQuickLockPinEnabled(false);
      await prefs.setQuickLockPin('');
    }
    if (!ref.mounted) return;
    ref.invalidate(settingsControllerProvider);
    state = const AuthSession(user: null, isLocked: false);
  }
}

final authControllerProvider = NotifierProvider<AuthController, AuthSession>(
  AuthController.new,
);

final hospitalApiClientProvider = Provider<HospitalApiClient>((ref) {
  final api = HospitalApiClient(rustCore: ref.watch(rustCoreServiceProvider));
  api.pinnedCaPem = ref.watch(appPreferencesProvider).cachedPinnedCaPem;
  return api;
});

final realtimeSyncServiceProvider = Provider<RealtimeSyncService>((ref) {
  final service = RealtimeSyncService(
    database: ref.watch(appDatabaseProvider),
    rustCore: ref.watch(rustCoreServiceProvider),
  );
  ref.onDispose(service.disconnect);
  return service;
});

import 'package:flutter_bloc/flutter_bloc.dart';
import '../../data/models/login_model.dart';
import '../../data/repositories/auth_repository.dart';

// Events
abstract class AuthEvent {}

class AuthCheckRequested extends AuthEvent {}

class AuthLoginSubmitted extends AuthEvent {
  final String username;
  final String password;

  AuthLoginSubmitted({
    required this.username,
    required this.password,
  });
}

class AuthLogoutRequested extends AuthEvent {}

class AuthTfaSubmitted extends AuthEvent {
  final String username;
  final String tfaTicket;
  final String tfaCode;

  AuthTfaSubmitted({
    required this.username,
    required this.tfaTicket,
    required this.tfaCode,
  });
}

class AuthTfaSetupSubmitted extends AuthEvent {
  final String username;
  final String tfaSetupTicket;
  final String tfaSecret;
  final String tfaUrl;
  final String tfaCode;

  AuthTfaSetupSubmitted({
    required this.username,
    required this.tfaSetupTicket,
    required this.tfaSecret,
    required this.tfaUrl,
    required this.tfaCode,
  });
}

class AuthTfaCancelled extends AuthEvent {}

// States
abstract class AuthState {}

class AuthInitial extends AuthState {}

class AuthLoading extends AuthState {}

class AuthUnauthenticated extends AuthState {
  final String? errorMessage;

  AuthUnauthenticated({this.errorMessage});
}

class AuthTfaRequiredState extends AuthState {
  final String username;
  final String tfaTicket;
  final String? errorMessage;

  AuthTfaRequiredState({
    required this.username,
    required this.tfaTicket,
    this.errorMessage,
  });
}

class AuthTfaSetupRequiredState extends AuthState {
  final String username;
  final String tfaSetupTicket;
  final String tfaSecret;
  final String tfaUrl;
  final String? errorMessage;

  AuthTfaSetupRequiredState({
    required this.username,
    required this.tfaSetupTicket,
    required this.tfaSecret,
    required this.tfaUrl,
    this.errorMessage,
  });
}

class AuthAuthenticated extends AuthState {
  final UserInfo userInfo;

  AuthAuthenticated({required this.userInfo});
}

class AuthBloc extends Bloc<AuthEvent, AuthState> {
  final AuthRepository _repository;

  AuthBloc(this._repository) : super(AuthInitial()) {
    on<AuthCheckRequested>(_onCheckRequested);
    on<AuthLoginSubmitted>(_onLoginSubmitted);
    on<AuthTfaSubmitted>(_onTfaSubmitted);
    on<AuthTfaSetupSubmitted>(_onTfaSetupSubmitted);
    on<AuthTfaCancelled>(_onTfaCancelled);
    on<AuthLogoutRequested>(_onLogoutRequested);
  }

  Future<void> _onCheckRequested(
    AuthCheckRequested event,
    Emitter<AuthState> emit,
  ) async {
    final isAuth = await _repository.isAuthenticated();
    if (isAuth) {
      final userInfo = await _repository.getUserInfo();
      if (userInfo != null) {
        emit(AuthAuthenticated(userInfo: userInfo));
        return;
      } else {
        await _repository.logout();
      }
    }
    emit(AuthUnauthenticated());
  }

  Future<void> _onLoginSubmitted(
    AuthLoginSubmitted event,
    Emitter<AuthState> emit,
  ) async {
    emit(AuthLoading());
    try {
      final result = await _repository.login(
        username: event.username,
        password: event.password,
      );
      if (result != null && result.requireTfaSetup) {
        emit(AuthTfaSetupRequiredState(
          username: result.username ?? event.username,
          tfaSetupTicket: result.tfaSetupTicket ?? '',
          tfaSecret: result.tfaSecret ?? '',
          tfaUrl: result.tfaUrl ?? '',
        ));
        return;
      }
      if (result != null && result.requireTfa) {
        emit(AuthTfaRequiredState(
          username: result.username ?? event.username,
          tfaTicket: result.tfaTicket ?? '',
        ));
        return;
      }
      final userInfo = result?.userInfo ?? await _repository.getUserInfo();
      if (userInfo == null) {
        await _repository.logout();
        emit(AuthUnauthenticated(
          errorMessage: 'Không thể xác thực thông tin tài khoản',
        ));
        return;
      }
      emit(AuthAuthenticated(userInfo: userInfo));
    } catch (e) {
      emit(AuthUnauthenticated(
        errorMessage: e.toString().replaceAll('Exception: ', ''),
      ));
    }
  }

  Future<void> _onTfaSubmitted(
    AuthTfaSubmitted event,
    Emitter<AuthState> emit,
  ) async {
    emit(AuthLoading());
    try {
      await _repository.login(
        username: event.username,
        password: '',
        tfaTicket: event.tfaTicket,
        tfaCode: event.tfaCode,
      );
      final userInfo = await _repository.getUserInfo();
      if (userInfo == null) {
        await _repository.logout();
        emit(AuthUnauthenticated(
          errorMessage: 'Không thể xác thực thông tin tài khoản',
        ));
        return;
      }
      emit(AuthAuthenticated(userInfo: userInfo));
    } catch (e) {
      emit(AuthTfaRequiredState(
        username: event.username,
        tfaTicket: event.tfaTicket,
        errorMessage: e.toString().replaceAll('Exception: ', ''),
      ));
    }
  }

  Future<void> _onTfaSetupSubmitted(
    AuthTfaSetupSubmitted event,
    Emitter<AuthState> emit,
  ) async {
    emit(AuthLoading());
    try {
      final result = await _repository.confirmTfaEnrollment(
        tfaSetupTicket: event.tfaSetupTicket,
        tfaCode: event.tfaCode,
      );
      final userInfo = result.userInfo ?? await _repository.getUserInfo();
      if (userInfo == null) {
        await _repository.logout();
        emit(AuthUnauthenticated(
          errorMessage: 'Không thể xác thực thông tin tài khoản',
        ));
        return;
      }
      emit(AuthAuthenticated(userInfo: userInfo));
    } catch (e) {
      emit(AuthTfaSetupRequiredState(
        username: event.username,
        tfaSetupTicket: event.tfaSetupTicket,
        tfaSecret: event.tfaSecret,
        tfaUrl: event.tfaUrl,
        errorMessage: e.toString().replaceAll('Exception: ', ''),
      ));
    }
  }

  Future<void> _onTfaCancelled(
    AuthTfaCancelled event,
    Emitter<AuthState> emit,
  ) async {
    emit(AuthUnauthenticated());
  }

  Future<void> _onLogoutRequested(
    AuthLogoutRequested event,
    Emitter<AuthState> emit,
  ) async {
    await _repository.logout();
    emit(AuthUnauthenticated());
  }
}

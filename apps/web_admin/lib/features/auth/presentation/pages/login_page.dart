// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/theme_cubit.dart';
import '../../../../shared/widgets/api_connection_badge.dart';
import '../bloc/auth_bloc.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _tfaCodeController = TextEditingController();
  bool _obscurePassword = true;
  String? _activeTfaTicket;
  String? _activeTfaUsername;

  @override
  void initState() {
    super.initState();
    final authState = context.read<AuthBloc>().state;
    if (authState is AuthInitial) {
      context.read<AuthBloc>().add(AuthCheckRequested());
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    _tfaCodeController.dispose();
    super.dispose();
  }

  void _submit() {
    if (context.read<AuthBloc>().state is AuthLoading) return;
    if (!_formKey.currentState!.validate()) return;
    context.read<AuthBloc>().add(AuthLoginSubmitted(
          username: _usernameController.text.trim(),
          password: _passwordController.text,
        ));
  }

  void _submitTfa() {
    final code = _tfaCodeController.text.trim();
    if (code.length != 6) return;
    if (_activeTfaTicket == null || _activeTfaUsername == null) return;
    context.read<AuthBloc>().add(AuthTfaSubmitted(
          username: _activeTfaUsername!,
          tfaTicket: _activeTfaTicket!,
          tfaCode: code,
        ));
  }

  void _cancelTfa() {
    setState(() {
      _activeTfaTicket = null;
      _activeTfaUsername = null;
      _tfaCodeController.clear();
    });
    context.read<AuthBloc>().add(AuthTfaCancelled());
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Stack(
          children: [
            const Positioned(
              top: 20,
              left: 16,
              child: ApiConnectionBadge(),
            ),
            Positioned(
              top: 16,
              right: 16,
              child: Container(
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius:
                      BorderRadius.circular(AppDesignTokens.radiusControl),
                  border: Border.all(color: colors.border),
                ),
                child: IconButton(
                  tooltip: isDark
                      ? 'Chuyển sang Chế độ Sáng'
                      : 'Chuyển sang Chế độ Tối',
                  icon: AnimatedSwitcher(
                    duration: AppDesignTokens.fast,
                    child: isDark
                        ? Icon(
                            Icons.light_mode_rounded,
                            key: const ValueKey('light'),
                            color: colors.textSecondary,
                            size: 18,
                          )
                        : Icon(
                            Icons.dark_mode_rounded,
                            key: const ValueKey('dark'),
                            color: colors.textSecondary,
                            size: 18,
                          ),
                  ),
                  onPressed: () => context.read<ThemeCubit>().toggleTheme(),
                ),
              ),
            ),
            BlocConsumer<AuthBloc, AuthState>(
              listener: (context, state) {
                if (state is AuthAuthenticated) {
                  if (state.userInfo.isAdmin) {
                    context.go('/dashboard');
                  } else {
                    context.go('/devices');
                  }
                } else if (state is AuthTfaRequiredState) {
                  setState(() {
                    _activeTfaTicket = state.tfaTicket;
                    _activeTfaUsername = state.username;
                    _tfaCodeController.clear();
                  });
                } else if (state is AuthUnauthenticated) {
                  setState(() {
                    _activeTfaTicket = null;
                    _activeTfaUsername = null;
                    _tfaCodeController.clear();
                  });
                }
              },
              builder: (context, state) {
                final isTfaStep = _activeTfaTicket != null;
                final errorMessage = isTfaStep
                    ? (state is AuthTfaRequiredState
                        ? state.errorMessage
                        : null)
                    : (state is AuthUnauthenticated
                        ? state.errorMessage
                        : null);
                final isLoading = state is AuthLoading;

                return Padding(
                  padding: const EdgeInsets.only(top: 64),
                  child: Center(
                    child: SingleChildScrollView(
                      padding: context.isCompact
                          ? const EdgeInsets.all(16)
                          : const EdgeInsets.all(24),
                      child: Container(
                        width: 440 > context.viewportWidth - 32
                            ? context.viewportWidth - 32
                            : 440,
                        padding: context.isCompact
                            ? const EdgeInsets.all(24)
                            : const EdgeInsets.all(32),
                        constraints: const BoxConstraints(maxWidth: 440),
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(
                              AppDesignTokens.radiusPanel),
                          border: Border.all(color: colors.border),
                          boxShadow: isDark
                              ? const []
                              : AppDesignTokens.floatingShadow(false),
                        ),
                        child: isTfaStep
                            ? _buildTfaForm(
                                context, colors, errorMessage, isLoading)
                            : _buildLoginForm(
                                context, colors, errorMessage, isLoading),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoginForm(
    BuildContext context,
    AppColorPalette colors,
    String? errorMessage,
    bool isLoading,
  ) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): () {
          if (!isLoading) _submit();
        },
        const SingleActivator(LogicalKeyboardKey.numpadEnter): () {
          if (!isLoading) _submit();
        },
      },
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white,
                border: Border.all(color: colors.border, width: 1),
              ),
              child: ClipOval(
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Image.asset(
                    'assets/images/logo.jpg',
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stackTrace) => Icon(
                      Icons.local_hospital_rounded,
                      size: 32,
                      color: colors.primary,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'BVDKKH Workspace Admin',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 20,
                fontWeight: FontWeight.w500,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              'Cổng quản trị CNTT nội viện (Ed25519 JWT · Air-Gapped LAN)',
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 13,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            if (errorMessage != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.danger.withValues(alpha: 0.1),
                  borderRadius:
                      BorderRadius.circular(AppDesignTokens.radiusControl),
                  border: Border.all(
                    color: colors.danger.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.error_outline_rounded,
                        size: 16, color: colors.danger),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        errorMessage,
                        style: TextStyle(
                          color: colors.danger,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
            TextFormField(
              controller: _usernameController,
              textInputAction: TextInputAction.next,
              onFieldSubmitted: (_) => _submit(),
              style: TextStyle(color: colors.textPrimary, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Mã nhân viên',
                prefixIcon: Icon(
                  Icons.badge_outlined,
                  size: 18,
                  color: colors.textMuted,
                ),
              ),
              validator: (val) => val == null || val.isEmpty
                  ? 'Vui lòng nhập mã nhân viên'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _passwordController,
              obscureText: _obscurePassword,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _submit(),
              style: TextStyle(color: colors.textPrimary, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Mật khẩu',
                prefixIcon: Icon(
                  Icons.lock_outline_rounded,
                  size: 18,
                  color: colors.textMuted,
                ),
                suffixIcon: ExcludeFocus(
                  child: IconButton(
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_off_rounded
                          : Icons.visibility_rounded,
                      size: 18,
                      color: colors.textMuted,
                    ),
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                  ),
                ),
              ),
              validator: (val) =>
                  val == null || val.isEmpty ? 'Vui lòng nhập mật khẩu' : null,
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: colors.primary,
                  foregroundColor: colors.primaryButtonText,
                  shape: RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.circular(AppDesignTokens.radiusControl),
                  ),
                ),
                onPressed: isLoading ? null : _submit,
                child: isLoading
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.primaryButtonText,
                        ),
                      )
                    : const Text(
                        'Đăng nhập Hệ thống',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTfaForm(
    BuildContext context,
    AppColorPalette colors,
    String? errorMessage,
    bool isLoading,
  ) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): () {
          if (!isLoading) _submitTfa();
        },
        const SingleActivator(LogicalKeyboardKey.numpadEnter): () {
          if (!isLoading) _submitTfa();
        },
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colors.surfaceContainerHigh,
              border: Border.all(color: colors.border),
            ),
            child: Icon(
              Icons.phonelink_lock_rounded,
              size: 24,
              color: colors.primary,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Xác thực 2 yếu tố (2FA)',
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.w500,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(AppDesignTokens.radiusTag),
              border: Border.all(color: colors.border),
            ),
            child: Text(
              'Tài khoản: ${_activeTfaUsername ?? ""}',
              style: AppDesignTokens.mono(
                colors.textPrimary,
                size: 12,
                weight: FontWeight.w500,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Mở ứng dụng Google Authenticator trên điện thoại và nhập mã xác thực 6 chữ số.',
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: 13,
              height: 1.4,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          if (errorMessage != null && errorMessage != 'TfaRequired') ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.danger.withValues(alpha: 0.1),
                borderRadius:
                    BorderRadius.circular(AppDesignTokens.radiusControl),
                border: Border.all(
                  color: colors.danger.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.error_outline_rounded,
                      size: 16, color: colors.danger),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      errorMessage == 'TFA_Validate_Err'
                          ? 'Mã xác thực 2FA không chính xác hoặc đã hết hạn.'
                          : errorMessage,
                      style: TextStyle(
                        color: colors.danger,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          TextFormField(
            controller: _tfaCodeController,
            autofocus: true,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _submitTfa(),
            style: TextStyle(
              color: colors.textPrimary,
              fontFamily: 'monospace',
              fontSize: 24,
              fontWeight: FontWeight.w500,
              letterSpacing: 8,
              fontFeatures: AppDesignTokens.tabular,
            ),
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            decoration: InputDecoration(
              hintText: '000000',
              hintStyle: TextStyle(
                color: colors.textMuted.withValues(alpha: 0.35),
                fontFamily: 'monospace',
                letterSpacing: 8,
              ),
              prefixIcon: Icon(
                Icons.pin_outlined,
                size: 18,
                color: colors.textMuted,
              ),
              helperMaxLines: 3,
              helperText: 'Mã gồm 6 chữ số tự động làm mới mỗi 30 giây',
              helperStyle: TextStyle(
                color: colors.textMuted,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: colors.primary,
                foregroundColor: colors.primaryButtonText,
                shape: RoundedRectangleBorder(
                  borderRadius:
                      BorderRadius.circular(AppDesignTokens.radiusControl),
                ),
              ),
              onPressed: isLoading ? null : _submitTfa,
              child: isLoading
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.primaryButtonText,
                      ),
                    )
                  : const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.check_circle_outline_rounded, size: 18),
                        SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Xác nhận đăng nhập',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: TextButton.icon(
              icon: const Icon(Icons.arrow_back_rounded, size: 16),
              label: const Text('Quay lại đăng nhập'),
              style: TextButton.styleFrom(
                foregroundColor: colors.textSecondary,
              ),
              onPressed: isLoading ? null : _cancelTfa,
            ),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/services/desktop_system_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/hospital_brand_widgets.dart';
import '../../chat/providers/chat_providers.dart';
import '../../remote/presentation/support_ticket_dialog.dart';
import '../providers/auth_providers.dart';

class LoginScreen extends HookConsumerWidget {
  const LoginScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final prefs = ref.watch(appPreferencesProvider);
    final activeServerUrl = useState(prefs.lanServerUrl);
    final keepSignedIn = useState(prefs.keepSignedIn);
    final rememberCredentials = useState(prefs.rememberCredentials);
    final hasSavedCreds = useState(prefs.hasSavedCredentials);

    final isActivationMode = useState(false);
    final obscurePassword = useState(true);
    final employeeCodeController = useTextEditingController(
      text: prefs.rememberCredentials ? prefs.savedEmployeeCode : '',
    );
    final passwordController = useTextEditingController(
      text: prefs.rememberCredentials ? prefs.savedPassword : '',
    );
    final activationCodeController = useTextEditingController();
    final totpCodeController = useTextEditingController();
    final supportDialogOpenRef = useRef<bool>(false);

    void openSupportDialogOnce() {
      if (supportDialogOpenRef.value || !context.mounted) return;
      supportDialogOpenRef.value = true;
      showSupportTicketDialog(context, ref).whenComplete(() {
        supportDialogOpenRef.value = false;
      });
    }

    useEffect(() {
      bool handleGlobalKey(KeyEvent event) {
        if (event is! KeyDownEvent || !context.mounted) return false;
        final kb = HardwareKeyboard.instance;
        final isCtrl = kb.isControlPressed;
        final isAlt = kb.isAltPressed;
        final isShift = kb.isShiftPressed;
        final isMeta = kb.isMetaPressed;
        final key = event.logicalKey;
        final triggered =
            (key == LogicalKeyboardKey.f8 && !isCtrl && !isAlt && !isMeta) ||
            (isCtrl && isAlt && key == LogicalKeyboardKey.keyH) ||
            (isCtrl && isShift && key == LogicalKeyboardKey.keyH);
        if (!triggered) return false;
        openSupportDialogOnce();
        return true;
      }

      HardwareKeyboard.instance.addHandler(handleGlobalKey);
      final desktopSystem = ref.read(desktopSystemServiceProvider);
      desktopSystem.setOnOpenSupportDialog(openSupportDialogOnce);
      return () {
        HardwareKeyboard.instance.removeHandler(handleGlobalKey);
        desktopSystem.clearOnOpenSupportDialog(openSupportDialogOnce);
      };
    }, const []);

    Future<void> handleSubmit() async {
      final notifier = ref.read(authControllerProvider.notifier);
      if (auth.tfaSetupChallenge != null) {
        await notifier.confirmTfaSetup(totpCodeController.text);
        return;
      }
      if (auth.tfaChallenge != null) {
        await notifier.submitTfaCode(totpCodeController.text);
        return;
      }
      await (isActivationMode.value
          ? notifier.activateProvisionedAccount(
              employeeCode: employeeCodeController.text,
              activationCode: activationCodeController.text,
              newPassword: passwordController.text,
              keepSignedIn: keepSignedIn.value,
              rememberCredentials: rememberCredentials.value,
            )
          : notifier.signInWithEmployeeCode(
              employeeCode: employeeCodeController.text,
              password: passwordController.text,
              keepSignedIn: keepSignedIn.value,
              rememberCredentials: rememberCredentials.value,
            ));
    }

    final p = context.palette;

    Future<void> showServerConfigDialog() async {
      final urlController = TextEditingController(text: prefs.lanServerUrl);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Cấu hình máy chủ nội bộ (LAN)'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Hệ thống vận hành trong mạng cách ly 100%. Nhập địa chỉ máy chủ do Phòng CNTT cấp.',
                  style: TextStyle(fontSize: 13, color: p.inkSecondary),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlController,
                  decoration: const InputDecoration(
                    labelText: 'Địa chỉ máy chủ',
                    hintText: 'https://workspace.bvdkkh.local',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: () async {
                await prefs.setLanServerUrl(urlController.text);
                activeServerUrl.value = prefs.lanServerUrl;
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: const Text('Lưu cấu hình'),
            ),
          ],
        ),
      );
      urlController.dispose();
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f8): openSupportDialogOnce,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: p.surface,
      body: Row(
        children: [
          // Left institutional brand panel (Deep Navy #0E2346)
          Expanded(
            flex: 5,
            child: Container(
              color: AppTheme.railNavy,
              padding: const EdgeInsets.all(48),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Row(
                    children: [
                      HospitalAppLogo(size: 40, radius: 10),
                      SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'BVDKKH Workspace',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Bệnh viện Đa khoa Khánh Hòa',
                              style: TextStyle(
                                color: AppTheme.onRailMuted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const HospitalOfficialSeal(size: 56),
                          const SizedBox(height: 16),
                          const Text(
                            'Điều khiển từ xa &\nTrao đổi Nội bộ',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 30,
                              height: 1.2,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.5,
                            ),
                          ),
                          const SizedBox(height: 12),
                          const HospitalTricolorBar(width: 96, height: 3),
                          const SizedBox(height: 12),
                          const Text(
                            'Vận hành hoàn toàn trong mạng LAN bệnh viện. '
                            'Đăng nhập bằng mã nhân viên hoặc nhấn F8 để báo sự cố CNTT.',
                            style: TextStyle(
                              color: AppTheme.onRail,
                              fontSize: 13,
                              height: 1.45,
                            ),
                          ),
                          const SizedBox(height: 20),
                          OutlinedButton.icon(
                            key: const Key('login_f8_support_button'),
                            onPressed: openSupportDialogOnce,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: BorderSide(
                                color: Colors.white.withValues(alpha: 0.35),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            icon: const Icon(
                              Icons.support_agent_outlined,
                              size: 18,
                            ),
                            label: const Text('Báo sự cố CNTT (F8)'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Row(
                    children: [
                      Icon(
                        Icons.verified_user_outlined,
                        color: AppTheme.leafGreen,
                        size: 16,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Bảo mật Mức 1 • TLS 1.3 Nội bộ • AES-256-GCM • Audit Log',
                          style: TextStyle(
                            color: AppTheme.onRailMuted,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          // Right login / activation card
          Expanded(
            flex: 6,
            child: ColoredBox(
              color: p.canvas,
              child: Center(
                child: SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Container(
                      margin: const EdgeInsets.all(32),
                      padding: const EdgeInsets.all(32),
                      decoration: BoxDecoration(
                        color: p.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: p.border),
                      ),
                      child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (auth.tfaSetupChallenge != null) ...[
                          Text(
                            'Thiết lập 2FA bắt buộc',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w600,
                              color: p.inkPrimary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Tài khoản quản trị (${auth.tfaSetupChallenge!.employeeCode}) bắt buộc kích hoạt 2FA TOTP. Thêm khóa bí mật bên dưới vào ứng dụng Google/Microsoft Authenticator rồi nhập mã 6 số để xác nhận.',
                            style: TextStyle(fontSize: 13, color: p.inkSecondary),
                          ),
                          const SizedBox(height: 16),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: p.canvas,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: p.border),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: SelectableText(
                                    auth.tfaSetupChallenge!.tfaSecret,
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: p.primary,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Sao chép khóa bí mật',
                                  icon: const Icon(Icons.copy_rounded, size: 18),
                                  onPressed: () {
                                    Clipboard.setData(
                                      ClipboardData(
                                        text: auth.tfaSetupChallenge!.tfaSecret,
                                      ),
                                    );
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('Đã sao chép khóa bí mật 2FA'),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          TextField(
                            controller: totpCodeController,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(6),
                            ],
                            onSubmitted: (_) => handleSubmit(),
                            decoration: const InputDecoration(
                              labelText: 'Mã OTP 6 số xác nhận',
                              hintText: '000000',
                              prefixIcon: Icon(Icons.pin_outlined, size: 18),
                            ),
                          ),
                          if (auth.errorMessage != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              auth.errorMessage!,
                              style: TextStyle(color: p.crimsonInk, fontSize: 12),
                            ),
                          ],
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: auth.isSubmitting ? null : handleSubmit,
                            child: const Text('Kích hoạt 2FA & Đăng nhập'),
                          ),
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: auth.isSubmitting
                                ? null
                                : () {
                                    totpCodeController.clear();
                                    ref
                                        .read(authControllerProvider.notifier)
                                        .cancelTfa();
                                  },
                            child: const Text('Quay lại đăng nhập'),
                          ),
                        ] else if (auth.tfaChallenge != null) ...[
                          Text(
                            'Xác thực 2 bước (2FA)',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w600,
                              color: p.inkPrimary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Nhập mã OTP 6 chữ số từ ứng dụng Authenticator cho tài khoản ${auth.tfaChallenge!.employeeCode}.',
                            style: TextStyle(fontSize: 13, color: p.inkSecondary),
                          ),
                          const SizedBox(height: 16),
                          TextField(
                            controller: totpCodeController,
                            autofocus: true,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(6),
                            ],
                            onSubmitted: (_) => handleSubmit(),
                            decoration: const InputDecoration(
                              labelText: 'Mã OTP 6 số',
                              hintText: '000000',
                              prefixIcon: Icon(Icons.pin_outlined, size: 18),
                            ),
                          ),
                          if (auth.errorMessage != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              auth.errorMessage!,
                              style: TextStyle(color: p.crimsonInk, fontSize: 12),
                            ),
                          ],
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: auth.isSubmitting ? null : handleSubmit,
                            child: const Text('Xác nhận đăng nhập'),
                          ),
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: auth.isSubmitting
                                ? null
                                : () {
                                    totpCodeController.clear();
                                    ref
                                        .read(authControllerProvider.notifier)
                                        .cancelTfa();
                                  },
                            child: const Text('Quay lại đăng nhập'),
                          ),
                        ] else ...[
                        Text(
                          isActivationMode.value
                              ? 'Kích hoạt tài khoản mới'
                              : 'Đăng nhập nhân viên',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.3,
                            color: p.inkPrimary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          isActivationMode.value
                              ? 'Nhập mã kích hoạt dùng một lần do Phòng CNTT cấp'
                              : 'Sử dụng mã nhân viên và mật khẩu nội bộ bệnh viện',
                          style: TextStyle(
                            fontSize: 13,
                            color: p.inkSecondary,
                          ),
                        ),
                        const SizedBox(height: 24),
                        SegmentedButton<bool>(
                          segments: const [
                            ButtonSegment(
                              value: false,
                              label: Text('Đăng nhập'),
                            ),
                            ButtonSegment(
                              value: true,
                              label: Text('Kích hoạt lần đầu'),
                            ),
                          ],
                          selected: {isActivationMode.value},
                          onSelectionChanged: (sel) {
                            isActivationMode.value = sel.first;
                          },
                        ),
                        const SizedBox(height: 20),
                        TextField(
                          key: const Key('employee_code_field'),
                          controller: employeeCodeController,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Mã nhân viên',
                            hintText: 'VD: ADMIN001 hoặc NV0001',
                            prefixIcon: Icon(Icons.badge_outlined, size: 18),
                          ),
                        ),
                        if (isActivationMode.value) ...[
                          const SizedBox(height: 12),
                          TextField(
                            controller: activationCodeController,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: 'Mã kích hoạt (1 lần)',
                              prefixIcon: Icon(Icons.key_outlined, size: 18),
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        TextField(
                          key: const Key('password_field'),
                          controller: passwordController,
                          obscureText: obscurePassword.value,
                          onSubmitted: (_) => handleSubmit(),
                          decoration: InputDecoration(
                            labelText: isActivationMode.value
                                ? 'Mật khẩu mới (≥ 8 ký tự)'
                                : 'Mật khẩu',
                            prefixIcon: const Icon(
                              Icons.lock_outline,
                              size: 18,
                            ),
                            suffixIcon: IconButton(
                              onPressed: () {
                                obscurePassword.value = !obscurePassword.value;
                              },
                              icon: Icon(
                                obscurePassword.value
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                size: 18,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () {
                                keepSignedIn.value = !keepSignedIn.value;
                              },
                              child: Row(
                                children: [
                                  Checkbox(
                                    key: const Key('keep_signed_in_checkbox'),
                                    value: keepSignedIn.value,
                                    visualDensity: VisualDensity.compact,
                                    materialTapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    onChanged: (v) {
                                      keepSignedIn.value = v ?? false;
                                    },
                                  ),
                                  Expanded(
                                    child: Text(
                                      'Duy trì phiên đăng nhập',
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: p.inkSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () async {
                                final next = !rememberCredentials.value;
                                rememberCredentials.value = next;
                                if (!next && hasSavedCreds.value) {
                                  await prefs.clearSavedCredentials();
                                  hasSavedCreds.value = false;
                                }
                              },
                              child: Row(
                                children: [
                                  Checkbox(
                                    key: const Key(
                                      'remember_credentials_checkbox',
                                    ),
                                    value: rememberCredentials.value,
                                    visualDensity: VisualDensity.compact,
                                    materialTapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    onChanged: (v) async {
                                      final next = v ?? false;
                                      rememberCredentials.value = next;
                                      if (!next && hasSavedCreds.value) {
                                        await prefs.clearSavedCredentials();
                                        hasSavedCreds.value = false;
                                      }
                                    },
                                  ),
                                  Expanded(
                                    child: Text(
                                      'Lưu tài khoản & mật khẩu',
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: p.inkSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (hasSavedCreds.value) ...[
                          const SizedBox(height: 4),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              key: const Key('clear_saved_credentials_btn'),
                              onPressed: () async {
                                await prefs.clearSavedCredentials();
                                employeeCodeController.clear();
                                passwordController.clear();
                                rememberCredentials.value = false;
                                hasSavedCreds.value = false;
                              },
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                visualDensity: VisualDensity.compact,
                                foregroundColor: p.inkMuted,
                              ),
                              icon: const Icon(Icons.delete_outline, size: 15),
                              label: const Text(
                                'Xóa thông tin đã lưu',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                        ],
                        if (auth.errorMessage != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: p.crimsonSoft,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: p.crimsonBorder),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.error_outline,
                                  size: 16,
                                  color: p.crimsonInk,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    auth.errorMessage!,
                                    style: TextStyle(
                                      color: p.crimsonInk,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        FilledButton(
                          onPressed: auth.isSubmitting ? null : handleSubmit,
                          child: auth.isSubmitting
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: p.onPrimary,
                                  ),
                                )
                              : Text(
                                  isActivationMode.value
                                      ? 'Kích hoạt & Đăng nhập'
                                      : 'Đăng nhập',
                                ),
                        ),
                        const SizedBox(height: 20),
                        const Divider(),
                        const SizedBox(height: 12),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 180),
                              child: Text(
                                activeServerUrl.value,
                                overflow: TextOverflow.ellipsis,
                                style: AppTheme.tabular(
                                  TextStyle(
                                    fontSize: 12,
                                    color: p.inkMuted,
                                  ),
                                ),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: showServerConfigDialog,
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 8,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                              icon: const Icon(Icons.dns_outlined, size: 16),
                              label: const Text('Cấu hình máy chủ LAN'),
                            ),
                          ],
                        ),
                        ],
                      ],
                    ),
                  ),
                ),
                ),
              ),
            ),
          ),
        ],
      ),
      ),
      ),
    );
  }
}

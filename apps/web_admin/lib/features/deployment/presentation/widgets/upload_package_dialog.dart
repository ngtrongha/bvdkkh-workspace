import 'dart:math';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/app_dropdown.dart';
import '../../data/repositories/deployment_repository.dart';

/// Mẫu phần mềm phổ biến cho bệnh viện & văn phòng
class PackagePreset {
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final bool isScript;
  final String defaultName;
  final String defaultVersion;
  final String? suggestedPath;
  final String? scriptContent;
  final String? scriptType;
  final String suggestedExt;
  final String defaultInstallCmd;

  const PackagePreset({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    this.isScript = false,
    required this.defaultName,
    this.defaultVersion = '1.0.0',
    this.suggestedPath,
    this.scriptContent,
    this.scriptType,
    required this.suggestedExt,
    this.defaultInstallCmd = '',
  });
}

const List<PackagePreset> _kHospitalPresets = [
  PackagePreset(
    id: 'medibox_patch',
    title: 'Bản vá Medibox',
    subtitle: 'Cập nhật bản vá .zip cho Medibox',
    icon: Icons.healing_rounded,
    defaultName: 'Bản vá Medibox BV',
    suggestedPath: r'C:\Medibox\Medibox.exe',
    suggestedExt: '.zip',
  ),
  PackagePreset(
    id: 'his_patch',
    title: 'Bản vá HIS',
    subtitle: 'Cập nhật hệ thống HIS bệnh viện',
    icon: Icons.local_hospital_rounded,
    defaultName: 'Bản vá HIS Bệnh Viện',
    suggestedPath: r'C:\HIS\HIS.exe',
    suggestedExt: '.zip',
  ),
  PackagePreset(
    id: 'unikey',
    title: 'Bộ gõ UniKey',
    subtitle: 'Bộ gõ tiếng Việt tự động',
    icon: Icons.keyboard_rounded,
    defaultName: 'UniKey Tiếng Việt',
    suggestedExt: '.exe',
    defaultInstallCmd: '{FILE} /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-',
  ),
  PackagePreset(
    id: 'chrome',
    title: 'Google Chrome',
    subtitle: 'Trình duyệt web chuẩn',
    icon: Icons.public_rounded,
    defaultName: 'Google Chrome',
    suggestedExt: '.msi',
    defaultInstallCmd: 'msiexec /i "{FILE}" /qn /norestart',
  ),
  PackagePreset(
    id: 'foxit',
    title: 'Foxit PDF Reader',
    subtitle: 'Đọc bệnh án & file PDF',
    icon: Icons.picture_as_pdf_rounded,
    defaultName: 'Foxit PDF Reader',
    suggestedExt: '.exe',
    defaultInstallCmd: '{FILE} /VERYSILENT /NORESTART',
  ),
  PackagePreset(
    id: 'seven_zip',
    title: '7-Zip Giải nén',
    subtitle: 'Nén và giải nén tệp tin',
    icon: Icons.archive_rounded,
    defaultName: '7-Zip',
    suggestedExt: '.msi',
    defaultInstallCmd: 'msiexec /i "{FILE}" /qn /norestart',
  ),
  PackagePreset(
    id: 'cleanup_temp',
    title: 'Dọn rác máy trạm',
    subtitle: 'Xóa file rác, giải phóng ổ C:',
    icon: Icons.cleaning_services_rounded,
    isScript: true,
    defaultName: 'Dọn dẹp File Tạm & Rác Ổ C',
    scriptType: 'bat',
    suggestedExt: '.bat',
    scriptContent: '''@echo off
echo [1/3] Dang don dep User Temp...
del /s /f /q "%temp%\\*.*" >nul 2>&1
rd /s /q "%temp%" >nul 2>&1
md "%temp%" >nul 2>&1

echo [2/3] Dang don dep Windows Temp...
del /s /f /q "C:\\Windows\\Temp\\*.*" >nul 2>&1

echo [3/3] Dang don dep Prefetch...
del /s /f /q "C:\\Windows\\Prefetch\\*.*" >nul 2>&1

echo [OK] Hoan tat don dep he thong!
exit /b 0
''',
  ),
  PackagePreset(
    id: 'restart_service',
    title: 'Khởi động lại BVĐKKH - Remote',
    subtitle: 'Sửa lỗi kết nối điều khiển từ xa',
    icon: Icons.restart_alt_rounded,
    isScript: true,
    defaultName: 'Khởi động lại BVDKKH-Remote Service',
    scriptType: 'ps1',
    suggestedExt: '.ps1',
    scriptContent: '''# Restart BVDKKH-Remote Windows Service
\$ServiceName = "BVDKKH-Remote"
\$service = Get-Service -Name \$ServiceName -ErrorAction SilentlyContinue
if (\$service) {
    Restart-Service -Name \$ServiceName -Force -Verbose
    Write-Host "[OK] Da khoi dong lai dich vu BVDKKH-Remote thanh cong!"
} else {
    Write-Warning "[WARN] Khong tim thay dich vu BVDKKH-Remote tren may tram."
}
''',
  ),
];

class UploadPackageDialog extends StatefulWidget {
  final VoidCallback onSuccess;

  const UploadPackageDialog({
    super.key,
    required this.onSuccess,
  });

  static Future<void> show(
    BuildContext context, {
    required VoidCallback onSuccess,
  }) {
    return showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => UploadPackageDialog(onSuccess: onSuccess),
    );
  }

  @override
  State<UploadPackageDialog> createState() => _UploadPackageDialogState();
}

class _UploadPackageDialogState extends State<UploadPackageDialog>
    with SingleTickerProviderStateMixin {
  // Mode selection: Simple (for non-IT) vs Advanced (for IT admins)
  bool _isSimpleMode = true;

  late TabController _tabController;

  // File Upload State
  PlatformFile? _selectedFile;
  Uint8List? _fileBytes;
  final _fileNameController = TextEditingController();
  final _fileVersionController = TextEditingController(text: '1.0.0');
  final _fileDescController = TextEditingController();
  final _fileInstallCmdController = TextEditingController();
  final _fileUninstallCmdController = TextEditingController();
  final _fileSamplePathController = TextEditingController();
  String _fileOs = 'Windows';
  String _fileArch = 'x64';
  bool _showAdvancedFile = false;

  // Script State
  final _scriptNameController = TextEditingController();
  final _scriptVersionController = TextEditingController(text: '1.0.0');
  final _scriptDescController = TextEditingController();
  final _scriptContentController = TextEditingController();
  String _scriptType = 'ps1';
  String _scriptOs = 'Windows';
  final String _scriptArch = 'x64';

  PackagePreset? _selectedPreset;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _fileNameController.dispose();
    _fileVersionController.dispose();
    _fileDescController.dispose();
    _fileInstallCmdController.dispose();
    _fileUninstallCmdController.dispose();
    _fileSamplePathController.dispose();
    _scriptNameController.dispose();
    _scriptVersionController.dispose();
    _scriptDescController.dispose();
    _scriptContentController.dispose();
    super.dispose();
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
    final i = (log(bytes) / log(1024)).floor();
    return '${(bytes / pow(1024, i)).toStringAsFixed(1)} ${suffixes[i]}';
  }

  /// Trích xuất tên sạch và phiên bản từ tên tệp tin
  void _extractSmartNameAndVersion(String filename) {
    final dotIndex = filename.lastIndexOf('.');
    final baseName = dotIndex != -1 ? filename.substring(0, dotIndex) : filename;

    final versionRegex = RegExp(r'[vV]?(\d+(\.\d+)+([a-zA-Z0-9_-]+)?)');
    final match = versionRegex.firstMatch(baseName);

    String version = '1.0.0';
    String cleanName = baseName;

    if (match != null) {
      version = match.group(1) ?? '1.0.0';
      cleanName = baseName.replaceFirst(match.group(0)!, '');
    }

    cleanName = cleanName
        .replaceAll(
          RegExp(
            r'[-_. ]*(setup|installer|install|x64|x86|amd64|arm64|win|windows|release)[-_.]*',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'[-_]+'), ' ')
        .trim();

    if (cleanName.isEmpty) {
      cleanName = baseName;
    }

    cleanName = cleanName.split(' ').where((w) => w.isNotEmpty).map((w) {
      return w[0].toUpperCase() + w.substring(1);
    }).join(' ');

    _fileNameController.text = cleanName;
    _fileVersionController.text = version;
  }

  void _pickFile() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: [
          'exe',
          'msi',
          'zip',
          'ps1',
          'bat',
          'sh',
          'deb',
          'rpm',
          'tar.gz',
        ],
      );

      if (result.isNotEmpty) {
        final file = result.first;
        final bytes = await file.readAsBytes();
        setState(() {
          _selectedFile = file;
          _fileBytes = bytes;
          _extractSmartNameAndVersion(file.name);

          final ext = file.name.toLowerCase();
          if (ext.endsWith('.msi')) {
            _fileInstallCmdController.text = 'msiexec /i "${file.name}" /qn /norestart';
            _fileUninstallCmdController.text = 'msiexec /x "${file.name}" /qn /norestart';
          } else if (ext.endsWith('.exe')) {
            _fileInstallCmdController.text = '${file.name} /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-';
          } else if (ext.endsWith('.ps1')) {
            _fileInstallCmdController.text = 'powershell.exe -ExecutionPolicy Bypass -File ${file.name}';
          } else if (ext.endsWith('.bat')) {
            _fileInstallCmdController.text = 'cmd.exe /c ${file.name}';
          } else if (ext.endsWith('.sh')) {
            _fileInstallCmdController.text = 'bash ${file.name}';
            _fileOs = 'Linux';
          } else if (ext.endsWith('.deb')) {
            _fileInstallCmdController.text = 'dpkg -i ${file.name}';
            _fileOs = 'Linux';
          } else if (ext.endsWith('.rpm')) {
            _fileInstallCmdController.text = 'rpm -ivh ${file.name}';
            _fileOs = 'Linux';
          } else if (ext.endsWith('.zip')) {
            if (_fileSamplePathController.text.trim().isEmpty) {
              _fileSamplePathController.text = r'C:\Medibox\Medibox.exe';
            }
          }
        });
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, title: 'Không thể chọn file', description: e.toString());
      }
    }
  }

  void _applyPreset(PackagePreset preset) {
    setState(() {
      _selectedPreset = preset;
      if (preset.isScript) {
        _tabController.index = 1;
        _scriptNameController.text = preset.defaultName;
        _scriptDescController.text = preset.subtitle;
        _scriptType = preset.scriptType ?? 'ps1';
        _scriptContentController.text = preset.scriptContent ?? '';
      } else {
        _tabController.index = 0;
        _fileNameController.text = preset.defaultName;
        _fileDescController.text = preset.subtitle;
        if (preset.suggestedPath != null) {
          _fileSamplePathController.text = preset.suggestedPath!;
        }
        if (preset.defaultInstallCmd.isNotEmpty) {
          _fileInstallCmdController.text = preset.defaultInstallCmd;
        }
      }
    });

    AppToast.info(
      context,
      title: 'Đã chọn mẫu: ${preset.title}',
      description: preset.isScript
          ? 'Kịch bản đã sẵn sàng. Bạn có thể bấm "Lưu Script" ngay.'
          : 'Hãy bấm "Chọn File" để tải lên file cài đặt ${preset.suggestedExt} của bạn.',
    );
  }

  void _applyScriptTemplate(String template) {
    switch (template) {
      case 'restart_service':
        _scriptNameController.text = 'Khởi động lại Dịch vụ Hệ thống';
        _scriptDescController.text = 'Script tự động restart service trên máy trạm';
        _scriptType = 'ps1';
        _scriptContentController.text = '''# PowerShell Script: Restart Windows Service
\$ServiceName = "BVDKKH-Remote"

Write-Host "[INFO] Đang kiểm tra dịch vụ: \$ServiceName..."
\$service = Get-Service -Name \$ServiceName -ErrorAction SilentlyContinue

if (\$service) {
    Write-Host "[INFO] Trạng thái hiện tại: \$(\$service.Status)"
    Restart-Service -Name \$ServiceName -Force -Verbose
    Write-Host "[OK] Đã khởi động lại thành công \$ServiceName!"
} else {
    Write-Warning "[WARN] Không tìm thấy dịch vụ \$ServiceName trên máy trạm này."
}
''';
        break;

      case 'cleanup_temp':
        _scriptNameController.text = 'Dọn dẹp Thư mục Temp & Rác';
        _scriptDescController.text = 'Xóa file tạm Windows Temp, Prefetch để giải phóng ổ C:';
        _scriptType = 'bat';
        _scriptContentController.text = '''@echo off
echo ==============================================
echo   Dọn dẹp file tạm Windows tự động
echo ==============================================

echo [1/3] Đang dọn dẹp User Temp...
del /s /f /q "%temp%\\*.*" >nul 2>&1
rd /s /q "%temp%" >nul 2>&1
md "%temp%" >nul 2>&1

echo [2/3] Đang dọn dẹp Windows Temp...
del /s /f /q "C:\\Windows\\Temp\\*.*" >nul 2>&1

echo [3/3] Đang dọn dẹp Prefetch...
del /s /f /q "C:\\Windows\\Prefetch\\*.*" >nul 2>&1

echo [OK] Hoàn tất dọn dẹp hệ thống!
exit /b 0
''';
        break;

      case 'firewall_rule':
        _scriptNameController.text = 'Mở cổng Firewall / Ngoại lệ Mạng';
        _scriptDescController.text = 'Tạo rule Inbound/Outbound cho phần mềm nội bộ BV';
        _scriptType = 'ps1';
        _scriptContentController.text = '''# PowerShell Script: Cấu hình Windows Firewall
\$RuleName = "BenhVien_NoiBo_Rule"
\$Port = 21115..21119

Write-Host "[INFO] Thêm rule Firewall cho các cổng nội bộ..."
New-NetFirewallRule -DisplayName \$RuleName `
    -Direction Inbound `
    -LocalPort \$Port `
    -Protocol TCP `
    -Action Allow `
    -Profile Any `
    -ErrorAction SilentlyContinue

Write-Host "[OK] Đã mở firewall thành công cho \$RuleName!"
''';
        break;

      case 'winget_install':
        _scriptNameController.text = 'Cài đặt Google Chrome qua Winget';
        _scriptDescController.text = 'Cài đặt trình duyệt tự động từ Microsoft Winget';
        _scriptType = 'ps1';
        _scriptContentController.text = '''# PowerShell Script: Cài đặt phần mềm qua Winget
Write-Host "[INFO] Bắt đầu cài đặt Google Chrome..."
winget install --id Google.Chrome --silent --accept-source-agreements --accept-package-agreements

if (\$LASTEXITCODE -eq 0) {
    Write-Host "[OK] Cài đặt Google Chrome thành công!"
} else {
    Write-Warning "[LỖI] Cài đặt thất bại với mã lỗi: \$LASTEXITCODE"
}
''';
        break;

      default:
        break;
    }
    setState(() {});
  }

  void _submitFileUpload() async {
    final name = _fileNameController.text.trim();
    final version = _fileVersionController.text.trim();

    if (_selectedFile == null || _fileBytes == null) {
      AppToast.warning(context, title: 'Vui lòng chọn file cài đặt từ máy tính');
      return;
    }
    if (name.isEmpty) {
      AppToast.warning(context, title: 'Vui lòng nhập tên gói phần mềm');
      return;
    }
    if (version.isEmpty) {
      AppToast.warning(context, title: 'Vui lòng nhập phiên bản (ví dụ: 1.0.0)');
      return;
    }

    final isZip = _selectedFile!.name.toLowerCase().endsWith('.zip');
    final samplePath = _fileSamplePathController.text.trim();
    if (isZip && samplePath.isEmpty) {
      AppToast.warning(
        context,
        title: 'Vui lòng chọn hoặc nhập phần mềm cần cập nhật',
        description:
            'Bản vá dạng file .zip cần biết ứng dụng nào sẽ được ghi đè (ví dụ: C:\\Medibox\\Medibox.exe).',
      );
      return;
    }

    // Auto-generate safe install command if left blank
    String installCmd = _fileInstallCmdController.text.trim();
    if (installCmd.isEmpty) {
      final ext = _selectedFile!.name.toLowerCase();
      if (ext.endsWith('.msi')) {
        installCmd = 'msiexec /i "${_selectedFile!.name}" /qn /norestart';
      } else if (ext.endsWith('.exe')) {
        installCmd = '${_selectedFile!.name} /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-';
      } else if (ext.endsWith('.ps1')) {
        installCmd = 'powershell.exe -ExecutionPolicy Bypass -File "{FILE}"';
      } else if (ext.endsWith('.bat') || ext.endsWith('.cmd')) {
        installCmd = '"{FILE}"';
      }
    }

    setState(() => _isSubmitting = true);
    try {
      final success = await getIt<DeploymentRepository>().uploadPackage(
        name: name,
        version: version,
        os: _fileOs,
        architecture: _fileArch,
        installCommand: installCmd,
        uninstallCommand: _fileUninstallCmdController.text.trim(),
        description: _fileDescController.text.trim(),
        samplePath: samplePath,
        fileBytes: _fileBytes,
        fileName: _selectedFile!.name,
      );

      if (!mounted) return;
      if (success) {
        Navigator.of(context).pop();
        widget.onSuccess();
        AppToast.success(
          context,
          title: 'Tải lên thành công',
          description: 'Gói phần mềm "$name" đã sẵn sàng để phát lệnh triển khai.',
        );
      } else {
        AppToast.error(
          context,
          title: 'Tải lên thất bại',
          description: 'Máy chủ phản hồi lỗi khi lưu file.',
        );
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, title: 'Lỗi tải lên', description: e.toString());
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  void _submitScriptCreation() async {
    final name = _scriptNameController.text.trim();
    final version = _scriptVersionController.text.trim();
    final content = _scriptContentController.text.trim();

    if (name.isEmpty) {
      AppToast.warning(context, title: 'Vui lòng nhập tên kịch bản script');
      return;
    }
    if (content.isEmpty) {
      AppToast.warning(context, title: 'Nội dung script không được để trống');
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      final success = await getIt<DeploymentRepository>().uploadPackage(
        name: name,
        version: version.isEmpty ? '1.0.0' : version,
        os: _scriptOs,
        architecture: _scriptArch,
        description: _scriptDescController.text.trim(),
        scriptContent: content,
        scriptType: _scriptType,
      );

      if (!mounted) return;
      if (success) {
        Navigator.of(context).pop();
        widget.onSuccess();
        AppToast.success(
          context,
          title: 'Tạo Script thành công',
          description: 'Kịch bản "$name" đã được lưu vào kho phần mềm.',
        );
      } else {
        AppToast.error(context, title: 'Tạo script thất bại', description: 'Máy chủ phản hồi lỗi.');
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, title: 'Lỗi tạo script', description: e.toString());
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isZip = _selectedFile?.name.toLowerCase().endsWith('.zip') ?? false;

    return Dialog(
      backgroundColor: colors.surface,
      insetPadding:
          context.isCompact ? const EdgeInsets.all(8) : const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.border),
      ),
      child: Container(
        // Fixed 740px would clip on a phone; stretch to the viewport instead.
        width: context.isCompact ? double.infinity : 740,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.92,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top Header with Mode Switcher
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      _isSimpleMode ? Icons.auto_awesome_rounded : Icons.terminal_rounded,
                      color: colors.primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Thêm Phần Mềm / Kịch Bản Mới',
                              style: TextStyle(
                                color: colors.textPrimary,
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: _isSimpleMode
                                    ? colors.success.withValues(alpha: 0.15)
                                    : colors.warning.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: _isSimpleMode
                                      ? colors.success.withValues(alpha: 0.3)
                                      : colors.warning.withValues(alpha: 0.3),
                                ),
                              ),
                              child: Text(
                                _isSimpleMode ? 'Đơn giản' : 'Chuyên gia',
                                style: TextStyle(
                                  color: _isSimpleMode ? colors.success : colors.warning,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _isSimpleMode
                              ? 'Chế độ tự động thông minh: Tự cấu hình cờ chạy ngầm, không cần biết dòng lệnh'
                              : 'Chế độ kỹ thuật viên: Tùy chỉnh tham số dòng lệnh, kiến trúc và kịch bản nâng cao',
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Mode Switcher Toggle Button
                  Tooltip(
                    message: _isSimpleMode
                        ? 'Chuyển sang Chế độ Kỹ thuật viên để nhập lệnh command line'
                        : 'Chuyển về Chế độ Đơn giản (tự động hóa)',
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        side: BorderSide(color: colors.border),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: () => setState(() => _isSimpleMode = !_isSimpleMode),
                      icon: Icon(
                        _isSimpleMode ? Icons.tune_rounded : Icons.auto_awesome_rounded,
                        size: 15,
                        color: colors.primary,
                      ),
                      label: Text(
                        _isSimpleMode ? 'Kỹ thuật viên' : 'Đơn giản',
                        style: TextStyle(fontSize: 12, color: colors.textPrimary),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: Icon(Icons.close_rounded, color: colors.textSecondary),
                    onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // Tab Bar (Shown only in Expert Mode)
            if (!_isSimpleMode)
              Container(
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: colors.border)),
                  color: colors.surfaceDark.withValues(alpha: 0.5),
                ),
                child: TabBar(
                  controller: _tabController,
                  indicatorColor: colors.primary,
                  indicatorWeight: 3,
                  labelColor: colors.primary,
                  unselectedLabelColor: colors.textSecondary,
                  labelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                  tabs: const [
                    Tab(
                      icon: Icon(Icons.cloud_upload_outlined, size: 18),
                      text: 'Tải File Cài Đặt (.exe, .msi, .zip)',
                    ),
                    Tab(
                      icon: Icon(Icons.terminal_rounded, size: 18),
                      text: 'Soạn Script Trực Tiếp (.ps1, .bat)',
                    ),
                  ],
                ),
              ),

            // Dialog Body Content
            Flexible(
              child: _isSimpleMode
                  ? _buildSimpleModeBody(colors, isZip)
                  : TabBarView(
                      controller: _tabController,
                      children: [
                        _buildExpertFileUploadTab(colors, isZip),
                        _buildScriptEditorTab(colors),
                      ],
                    ),
            ),

            // Footer
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: colors.border)),
                color: colors.surfaceDark.withValues(alpha: 0.5),
              ),
              child: Row(
                children: [
                  if (_isSimpleMode)
                    Expanded(
                      child: Row(
                        children: [
                          Icon(Icons.shield_outlined, size: 16, color: colors.success),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Cài đặt chạy ngầm an toàn • Không làm gián đoạn người đang sử dụng máy',
                              style: TextStyle(color: colors.textSecondary, fontSize: 11),
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    const Spacer(),
                  OutlinedButton(
                    onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
                    child: const Text('Hủy'),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: colors.primaryButtonText,
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: _isSubmitting
                        ? null
                        : () {
                            if (_isSimpleMode) {
                              if (_selectedPreset != null && _selectedPreset!.isScript) {
                                _submitScriptCreation();
                              } else {
                                _submitFileUpload();
                              }
                            } else {
                              if (_tabController.index == 0) {
                                _submitFileUpload();
                              } else {
                                _submitScriptCreation();
                              }
                            }
                          },
                    icon: _isSubmitting
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.primaryButtonText,
                            ),
                          )
                        : const Icon(Icons.check_circle_outline_rounded, size: 18),
                    label: Text(
                      _isSubmitting
                          ? 'Đang lưu...'
                          : (_selectedPreset != null && _selectedPreset!.isScript
                              ? 'Lưu Script Triển Khai'
                              : 'Lưu Gói Cài Đặt'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // CHẾ ĐỘ ĐƠN GIẢN (SIMPLE MODE - DÀNH CHO NON-IT)
  // ===========================================================================

  Widget _buildSimpleModeBody(AppColorPalette colors, bool isZip) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. THANH MẪU PHẦN MỀM BỆNH VIỆN PHỔ BIẾN
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colors.surfaceDark,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.local_pharmacy_outlined, size: 16, color: colors.primary),
                    const SizedBox(width: 8),
                    Text(
                      'Mẫu cấu hình sẵn cho Bệnh viện & Văn phòng:',
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      'Nhấn để chọn nhanh',
                      style: TextStyle(color: colors.textMuted, fontSize: 11),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _kHospitalPresets.map((p) {
                    final isSelected = _selectedPreset?.id == p.id;
                    return InkWell(
                      onTap: () => _applyPreset(p),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? colors.primary.withValues(alpha: 0.15)
                              : colors.surface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isSelected ? colors.primary : colors.border,
                            width: isSelected ? 1.5 : 1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              p.icon,
                              size: 15,
                              color: isSelected ? colors.primary : colors.textSecondary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              p.title,
                              style: TextStyle(
                                color: isSelected ? colors.primary : colors.textPrimary,
                                fontSize: 12,
                                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Nếu chọn preset là Script tiện ích (như dọn rác, restart service)
          if (_selectedPreset != null && _selectedPreset!.isScript) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colors.success.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.success.withValues(alpha: 0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.check_circle_rounded, size: 20, color: colors.success),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Kịch bản tự động: ${_selectedPreset!.title}',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => setState(() => _selectedPreset = null),
                        icon: const Icon(Icons.close_rounded, size: 16),
                        label: const Text('Bỏ chọn'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${_selectedPreset!.subtitle}. Kịch bản này đã được kiểm nghiệm an toàn để chạy trên toàn bộ máy trạm bệnh viện.',
                    style: TextStyle(color: colors.textSecondary, fontSize: 12),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _scriptNameController,
                    style: TextStyle(color: colors.textPrimary, fontSize: 13),
                    decoration: const InputDecoration(
                      labelText: 'Tên kịch bản hiển thị *',
                      isDense: true,
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            // 2. KHU VỰC CHỌN TỆP CÀI ĐẶT
            InkWell(
              onTap: _isSubmitting ? null : _pickFile,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: _selectedFile != null
                      ? colors.primary.withValues(alpha: 0.05)
                      : colors.surfaceDark,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _selectedFile != null
                        ? colors.primary.withValues(alpha: 0.5)
                        : colors.border,
                    width: _selectedFile != null ? 1.5 : 1,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: (_selectedFile != null ? colors.primary : colors.textSecondary)
                            .withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        _selectedFile != null
                            ? (isZip
                                ? Icons.folder_zip_rounded
                                : Icons.insert_drive_file_rounded)
                            : Icons.cloud_upload_rounded,
                        color: _selectedFile != null ? colors.primary : colors.textSecondary,
                        size: 32,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _selectedFile != null
                                ? _selectedFile!.name
                                : 'Nhấn để chọn file cài đặt (.exe, .msi, .zip) từ máy tính',
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _selectedFile != null
                                ? 'Dung lượng: ${_formatBytes(_fileBytes?.length ?? 0)} • Nhấn để thay đổi tệp khác'
                                : 'Hỗ trợ: .exe (Trình cài đặt), .msi (Windows Installer), .zip (Bản vá phần mềm)',
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: _isSubmitting ? null : _pickFile,
                      icon: const Icon(Icons.folder_open_rounded, size: 16),
                      label: Text(_selectedFile != null ? 'Đổi File' : 'Chọn File'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: colors.surface,
                        foregroundColor: colors.textPrimary,
                        side: BorderSide(color: colors.border),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // 3. HUY HIỆU TỰ ĐỘNG NHẬN DIỆN THÔNG MINH
            if (_selectedFile != null) ...[
              const SizedBox(height: 12),
              _buildSmartFileTypeBadge(colors),
            ],

            const SizedBox(height: 18),

            // 4. TÊN VÀ PHIÊN BẢN (ĐƯỢC TỰ ĐỘNG ĐIỀN)
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _fileNameController,
                    style: TextStyle(color: colors.textPrimary, fontSize: 13),
                    decoration: const InputDecoration(
                      labelText: 'Tên phần mềm hiển thị *',
                      hintText: 'VD: Google Chrome, UniKey...',
                      prefixIcon: Icon(Icons.badge_outlined, size: 18),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _fileVersionController,
                    style: TextStyle(color: colors.textPrimary, fontSize: 13),
                    decoration: const InputDecoration(
                      labelText: 'Phiên bản *',
                      hintText: '1.0.0',
                      prefixIcon: Icon(Icons.tag_rounded, size: 18),
                    ),
                  ),
                ),
              ],
            ),

            // 5. NẾU LÀ BẢN VÁ .ZIP: HƯỚNG DẪN TRỰC QUAN CHO PHẦN MỀM BỆNH VIỆN
            if (isZip) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: colors.warning.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colors.warning.withValues(alpha: 0.35)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.medical_services_rounded, size: 18, color: colors.warning),
                        const SizedBox(width: 8),
                        Text(
                          'Cập nhật phần mềm nào trên máy tính Bệnh viện?',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.w500,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Agent sẽ tự động giải nén và ghi đè nội dung file zip vào đúng thư mục phần mềm đó (kèm tự động sao lưu file cũ dự phòng).',
                      style: TextStyle(color: colors.textSecondary, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _buildHospitalAppChip('Medibox', r'C:\Medibox\Medibox.exe', colors),
                        _buildHospitalAppChip('HIS Bệnh Viện', r'C:\HIS\HIS.exe', colors),
                        _buildHospitalAppChip('LIS Xét Nghiệm', r'C:\LIS\LIS.exe', colors),
                        _buildHospitalAppChip('PACS Hình Ảnh', r'C:\PACS\PACS.exe', colors),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _fileSamplePathController,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 13,
                        fontFamily: 'monospace',
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Đường dẫn thư mục phần mềm đích trên máy trạm *',
                        hintText: r'VD: C:\Medibox\Medibox.exe hoặc C:\HIS\HIS.exe',
                        helperText:
                            'Hệ thống tự động dò tìm ổ D:, E:... nếu máy tính bệnh viện cài khác ổ C:.',
                        helperMaxLines: 2,
                        isDense: true,
                        prefixIcon: Icon(Icons.folder_open_rounded, size: 18),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 14),
            TextField(
              controller: _fileDescController,
              maxLines: 2,
              style: TextStyle(color: colors.textPrimary, fontSize: 13),
              decoration: const InputDecoration(
                labelText: 'Ghi chú cho kỹ thuật viên (tùy chọn)',
                hintText: 'Nhập thông tin cập nhật, tính năng mới hoặc lưu ý...',
                prefixIcon: Icon(Icons.notes_rounded, size: 18),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSmartFileTypeBadge(AppColorPalette colors) {
    final fileName = _selectedFile!.name.toLowerCase();
    String badgeTitle = '';
    String badgeDesc = '';
    IconData icon = Icons.info_outline_rounded;
    Color badgeColor = colors.primary;

    if (fileName.endsWith('.msi')) {
      badgeTitle = 'Windows Installer (.msi) — Tiêu chuẩn Microsoft';
      badgeDesc = 'Tự động áp dụng lệnh chạy ngầm /qn /norestart. Người dùng không thấy cửa sổ hiện lên.';
      icon = Icons.verified_rounded;
      badgeColor = colors.success;
    } else if (fileName.endsWith('.exe')) {
      badgeTitle = 'Tệp thực thi Windows (.exe)';
      badgeDesc = 'Tự động cấu hình cờ cài đặt im lặng (/VERYSILENT). Không yêu cầu người dùng thao tác.';
      icon = Icons.auto_awesome_rounded;
      badgeColor = colors.primary;
    } else if (fileName.endsWith('.zip')) {
      badgeTitle = 'Bản vá cập nhật (.zip)';
      badgeDesc = 'Tự động giải nén và ghi đè vào thư mục phần mềm đích (có cơ chế tự phục hồi backup).';
      icon = Icons.healing_rounded;
      badgeColor = colors.warning;
    } else {
      badgeTitle = 'Tệp kịch bản tự động';
      badgeDesc = 'Tự động thực thi an toàn với quyền quản trị viên hệ thống.';
      icon = Icons.terminal_rounded;
      badgeColor = colors.info;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: badgeColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: badgeColor.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: badgeColor),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  badgeTitle,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
                Text(
                  badgeDesc,
                  style: TextStyle(color: colors.textSecondary, fontSize: 11),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHospitalAppChip(String name, String samplePath, AppColorPalette colors) {
    final isSelected = _fileSamplePathController.text.trim() == samplePath;
    return ChoiceChip(
      label: Text(name, style: const TextStyle(fontSize: 12)),
      selected: isSelected,
      selectedColor: colors.primary.withValues(alpha: 0.2),
      onSelected: (selected) {
        if (selected) {
          setState(() {
            _fileSamplePathController.text = samplePath;
          });
        }
      },
    );
  }

  Widget _buildExpertFileUploadTab(AppColorPalette colors, bool isZip) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // File Picker Box
          InkWell(
            onTap: _isSubmitting ? null : _pickFile,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: _selectedFile != null
                    ? colors.primary.withValues(alpha: 0.05)
                    : colors.surfaceDark,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _selectedFile != null
                      ? colors.primary.withValues(alpha: 0.5)
                      : colors.border,
                  style: BorderStyle.solid,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: (_selectedFile != null ? colors.primary : colors.textSecondary)
                          .withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      _selectedFile != null
                          ? (isZip
                              ? Icons.folder_zip_rounded
                              : Icons.insert_drive_file_rounded)
                          : Icons.file_upload_outlined,
                      color: _selectedFile != null ? colors.primary : colors.textSecondary,
                      size: 28,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _selectedFile != null
                              ? _selectedFile!.name
                              : 'Nhấn để chọn file cài đặt từ máy tính',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _selectedFile != null
                              ? 'Dung lượng: ${_formatBytes(_fileBytes?.length ?? 0)} • Nhấn để đổi file khác'
                              : 'Hỗ trợ: .exe, .msi, .zip (bản vá), .ps1, .bat, .sh, .deb, .rpm',
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: _isSubmitting ? null : _pickFile,
                    icon: const Icon(Icons.folder_open_rounded, size: 16),
                    label: Text(_selectedFile != null ? 'Thay đổi' : 'Chọn File'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colors.surface,
                      foregroundColor: colors.textPrimary,
                      side: BorderSide(color: colors.border),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),

          // Name and Version Row
          Row(
            children: [
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _fileNameController,
                  style: TextStyle(color: colors.textPrimary, fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'Tên gói phần mềm *',
                    hintText: 'VD: Google Chrome, Medibox Update',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _fileVersionController,
                  style: TextStyle(color: colors.textPrimary, fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'Phiên bản *',
                    hintText: '1.0.0',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // OS and Architecture Row
          Row(
            children: [
              Expanded(
                child: AppDropdown<AppDropdownItem<String>>(
                  labelText: 'Hệ điều hành',
                  items: const [
                    AppDropdownItem<String>(value: 'Windows', label: 'Windows'),
                    AppDropdownItem<String>(value: 'Linux', label: 'Linux'),
                    AppDropdownItem<String>(value: 'macOS', label: 'macOS'),
                  ],
                  initialItem: const [
                    AppDropdownItem<String>(value: 'Windows', label: 'Windows'),
                    AppDropdownItem<String>(value: 'Linux', label: 'Linux'),
                    AppDropdownItem<String>(value: 'macOS', label: 'macOS'),
                  ].firstWhere((it) => it.value == _fileOs,
                      orElse: () =>
                          const AppDropdownItem<String>(value: 'Windows', label: 'Windows')),
                  onChanged: _isSubmitting
                      ? null
                      : (it) => setState(() => _fileOs = it?.value ?? 'Windows'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppDropdown<AppDropdownItem<String>>(
                  labelText: 'Kiến trúc máy trạm',
                  items: const [
                    AppDropdownItem<String>(value: 'x64', label: 'x64 (64-bit)'),
                    AppDropdownItem<String>(value: 'x86', label: 'x86 (32-bit)'),
                    AppDropdownItem<String>(value: 'arm64', label: 'ARM64'),
                    AppDropdownItem<String>(value: 'all', label: 'Tất cả (Universal)'),
                  ],
                  initialItem: const [
                    AppDropdownItem<String>(value: 'x64', label: 'x64 (64-bit)'),
                    AppDropdownItem<String>(value: 'x86', label: 'x86 (32-bit)'),
                    AppDropdownItem<String>(value: 'arm64', label: 'ARM64'),
                    AppDropdownItem<String>(value: 'all', label: 'Tất cả (Universal)'),
                  ].firstWhere((it) => it.value == _fileArch,
                      orElse: () =>
                          const AppDropdownItem<String>(value: 'x64', label: 'x64 (64-bit)')),
                  onChanged: _isSubmitting
                      ? null
                      : (it) => setState(() => _fileArch = it?.value ?? 'x64'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Silent Install Command
          TextField(
            controller: _fileInstallCmdController,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 13,
              fontFamily: 'monospace',
            ),
            decoration: InputDecoration(
              labelText: 'Lệnh cài đặt chạy ngầm (Silent Install Command)',
              hintText: 'VD: setup.exe /VERYSILENT /NORESTART',
              helperText:
                  'Hệ thống tự động điền tham số chuẩn cho .msi / .exe. Bạn có thể tùy chỉnh thêm cờ cài đặt.',
              helperMaxLines: 2,
              suffixIcon: IconButton(
                icon: const Icon(Icons.help_outline_rounded, size: 18),
                tooltip: 'Gợi ý cờ chạy ngầm',
                onPressed: () {
                  _showSilentFlagsDialog(colors);
                },
              ),
            ),
          ),

          // If ZIP: Sample path helper box
          if (isZip) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.warning.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.warning.withValues(alpha: 0.4)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.auto_fix_high_rounded, size: 18, color: colors.warning),
                      const SizedBox(width: 8),
                      Text(
                        'Chế độ Bản vá thay thế (.zip)',
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w500,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Agent BVĐKKH - Remote sẽ giải nén và ghi đè nội dung file zip vào thư mục chứa file đích bên dưới. Tự động tìm đúng ổ đĩa nếu máy trạm cài trên ổ D: thay vì C:.',
                    style: TextStyle(color: colors.textSecondary, fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _fileSamplePathController,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 13,
                      fontFamily: 'monospace',
                    ),
                    decoration: InputDecoration(
                      labelText: 'Đường dẫn mẫu đến file đích trên máy trạm',
                      hintText: r'VD: C:\Work\M3Soft_DKKhanhHoa\Medibox.exe',
                      isDense: true,
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 14),
          TextField(
            controller: _fileDescController,
            maxLines: 2,
            style: TextStyle(color: colors.textPrimary, fontSize: 13),
            decoration: const InputDecoration(
              labelText: 'Mô tả hoặc ghi chú gói phần mềm',
              hintText: 'Nhập ghi chú cho kỹ thuật viên...',
            ),
          ),

          const SizedBox(height: 14),
          // Advanced Options Toggle
          InkWell(
            onTap: () => setState(() => _showAdvancedFile = !_showAdvancedFile),
            child: Row(
              children: [
                Icon(
                  _showAdvancedFile ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                  size: 18,
                  color: colors.primary,
                ),
                const SizedBox(width: 6),
                Text(
                  _showAdvancedFile ? 'Ẩn tùy chọn nâng cao' : 'Hiển thị tùy chọn nâng cao (Gỡ cài đặt)',
                  style: TextStyle(
                    color: colors.primary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          if (_showAdvancedFile) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _fileUninstallCmdController,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 13,
                fontFamily: 'monospace',
              ),
              decoration: const InputDecoration(
                labelText: 'Lệnh gỡ cài đặt (Uninstall Command)',
                hintText: 'VD: msiexec /x "%PACKAGE_FILE%" /qn',
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildScriptEditorTab(AppColorPalette colors) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Template Selector Bar
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.surfaceDark,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: colors.border),
            ),
            child: Row(
              children: [
                Icon(Icons.auto_awesome_rounded, size: 18, color: colors.primary),
                const SizedBox(width: 8),
                Text(
                  'Mẫu Script có sẵn:',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _buildTemplateChip('Restart Service', 'restart_service', colors),
                      _buildTemplateChip('Dọn dẹp Temp', 'cleanup_temp', colors),
                      _buildTemplateChip('Mở Firewall', 'firewall_rule', colors),
                      _buildTemplateChip('Cài Chrome (Winget)', 'winget_install', colors),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Script Name & Type Row
          Row(
            children: [
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _scriptNameController,
                  style: TextStyle(color: colors.textPrimary, fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'Tên Kịch Bản Script *',
                    hintText: 'VD: Dọn rác hệ thống định kỳ',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppDropdown<AppDropdownItem<String>>(
                  labelText: 'Loại Script',
                  items: const [
                    AppDropdownItem<String>(value: 'ps1', label: 'PowerShell (.ps1)'),
                    AppDropdownItem<String>(value: 'bat', label: 'Batch Script (.bat)'),
                    AppDropdownItem<String>(value: 'sh', label: 'Linux Bash (.sh)'),
                  ],
                  initialItem: const [
                    AppDropdownItem<String>(value: 'ps1', label: 'PowerShell (.ps1)'),
                    AppDropdownItem<String>(value: 'bat', label: 'Batch Script (.bat)'),
                    AppDropdownItem<String>(value: 'sh', label: 'Linux Bash (.sh)'),
                  ].firstWhere((it) => it.value == _scriptType,
                      orElse: () =>
                          const AppDropdownItem<String>(value: 'ps1', label: 'PowerShell (.ps1)')),
                  onChanged: _isSubmitting
                      ? null
                      : (it) => setState(() {
                            _scriptType = it?.value ?? 'ps1';
                            if (_scriptType == 'sh') {
                              _scriptOs = 'Linux';
                            } else {
                              _scriptOs = 'Windows';
                            }
                          }),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Script Code Editor
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Nội dung Kịch bản (${_scriptType.toUpperCase()}) *',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    'Thực thi dưới quyền SYSTEM / Administrator',
                    style: TextStyle(
                      color: colors.textMuted,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Container(
                decoration: BoxDecoration(
                  color: colors.surfaceDark,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: colors.border),
                ),
                child: TextField(
                  controller: _scriptContentController,
                  maxLines: 12,
                  minLines: 8,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 13,
                    fontFamily: 'monospace',
                    height: 1.4,
                  ),
                  decoration: InputDecoration(
                    hintText: '# Nhập mã script tại đây...\nWrite-Host "Bắt đầu triển khai..."',
                    hintStyle: TextStyle(
                      color: colors.textSecondary.withValues(alpha: 0.4),
                      fontFamily: 'monospace',
                    ),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.all(14),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          TextField(
            controller: _scriptDescController,
            maxLines: 2,
            style: TextStyle(color: colors.textPrimary, fontSize: 13),
            decoration: const InputDecoration(
              labelText: 'Mô tả kịch bản',
              hintText: 'Nhập mục đích và hướng dẫn sử dụng...',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTemplateChip(String label, String key, AppColorPalette colors) {
    return ActionChip(
      label: Text(label, style: const TextStyle(fontSize: 11)),
      backgroundColor: colors.surface,
      side: BorderSide(color: colors.border),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      onPressed: () => _applyScriptTemplate(key),
    );
  }

  void _showSilentFlagsDialog(AppColorPalette colors) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Gợi ý Cờ Cài Đặt Chạy Ngầm (Silent Flags)'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildFlagTip('Microsoft Installer (.msi)', 'msiexec /i "%PACKAGE_FILE%" /qn /norestart', colors),
              const SizedBox(height: 10),
              _buildFlagTip('Inno Setup (.exe)', '%PACKAGE_FILE% /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-', colors),
              const SizedBox(height: 10),
              _buildFlagTip('Nullsoft NSIS (.exe)', '%PACKAGE_FILE% /S', colors),
              const SizedBox(height: 10),
              _buildFlagTip('InstallShield (.exe)', '%PACKAGE_FILE% /s /v"/qn"', colors),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Đóng'),
          ),
        ],
      ),
    );
  }

  Widget _buildFlagTip(String title, String cmd, AppColorPalette colors) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.surfaceDark,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(color: colors.primary, fontWeight: FontWeight.w600, fontSize: 12)),
          const SizedBox(height: 4),
          SelectableText(
            cmd,
            style: TextStyle(color: colors.textPrimary, fontFamily: 'monospace', fontSize: 12),
          ),
        ],
      ),
    );
  }
}

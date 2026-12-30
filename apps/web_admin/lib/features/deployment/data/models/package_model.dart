class PackageModel {
  final int id;
  final String name;
  final String version;
  final String fileName;
  final int fileSize;
  final String sha256;
  final String os;
  final String architecture;
  final String installCommand;
  final String uninstallCommand;
  final String description;
  final bool isActive;
  final String preCheckRegKey;
  final String preCheckRegValue;
  final String preCheckRegType;
  final String preCheckRegCompare;
  final String preCheckRegExpected;
  final String samplePath;
  final String createdAt;

  const PackageModel({
    required this.id,
    required this.name,
    required this.version,
    required this.fileName,
    required this.fileSize,
    required this.sha256,
    required this.os,
    required this.architecture,
    required this.installCommand,
    required this.uninstallCommand,
    required this.description,
    required this.isActive,
    this.preCheckRegKey = '',
    this.preCheckRegValue = '',
    this.preCheckRegType = '',
    this.preCheckRegCompare = '',
    this.preCheckRegExpected = '',
    required this.samplePath,
    required this.createdAt,
  });

  String get formattedSize {
    if (fileSize < 1024) return '$fileSize B';
    if (fileSize < 1024 * 1024) {
      return '${(fileSize / 1024).toStringAsFixed(1)} KB';
    }
    return '${(fileSize / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  bool get isZip => fileName.toLowerCase().endsWith('.zip');
  bool get isScript =>
      fileName.toLowerCase().endsWith('.ps1') ||
      fileName.toLowerCase().endsWith('.bat') ||
      fileName.toLowerCase().endsWith('.sh');
  bool get isMsi => fileName.toLowerCase().endsWith('.msi');
  bool get isExe => fileName.toLowerCase().endsWith('.exe');

  String get typeLabel {
    if (isZip) return 'Bản vá (ZIP)';
    if (fileName.toLowerCase().endsWith('.ps1')) return 'PowerShell';
    if (fileName.toLowerCase().endsWith('.bat')) return 'Batch Script';
    if (fileName.toLowerCase().endsWith('.sh')) return 'Shell Script';
    if (isMsi) return 'Gói MSI';
    if (isExe) return 'Bộ cài EXE';
    return 'Phần mềm';
  }

  factory PackageModel.fromJson(Map<String, dynamic> json) {
    return PackageModel(
      id: json['id'] as int? ?? 0,
      name: json['name']?.toString() ?? '',
      version: json['version']?.toString() ?? '',
      fileName: json['file_name']?.toString() ?? '',
      fileSize: (json['file_size'] as num?)?.toInt() ?? 0,
      sha256: json['sha256']?.toString() ?? '',
      os: json['os']?.toString() ?? 'Windows',
      architecture: json['architecture']?.toString() ?? 'x64',
      installCommand: json['install_command']?.toString() ?? '',
      uninstallCommand: json['uninstall_command']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      isActive: json['is_active'] == 1 || json['is_active'] == true,
      preCheckRegKey: json['pre_check_reg_key']?.toString() ?? '',
      preCheckRegValue: json['pre_check_reg_value']?.toString() ?? '',
      preCheckRegType: json['pre_check_reg_type']?.toString() ?? '',
      preCheckRegCompare: json['pre_check_reg_compare']?.toString() ?? '',
      preCheckRegExpected: json['pre_check_reg_expected']?.toString() ?? '',
      samplePath: json['sample_path']?.toString() ?? '',
      createdAt: json['created_at']?.toString() ?? '',
    );
  }
}

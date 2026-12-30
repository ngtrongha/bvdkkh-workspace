import 'package:file_picker/file_picker.dart' hide FileType;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../core/utils/responsive_utils.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/protocol/bvdkkh_remote_protocol.dart';
import '../../data/services/file_transfer_service.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/bvdkkh_remote_connection.dart';
import '../bloc/file_transfer/file_transfer_bloc.dart';
import '../bloc/file_transfer/file_transfer_event.dart';
import '../bloc/file_transfer/file_transfer_state.dart';

class FileManagerDialog extends StatelessWidget {
  final BvdkkhRemoteConnection connection;
  final String peerHostname;

  const FileManagerDialog({
    super.key,
    required this.connection,
    required this.peerHostname,
  });

  static Future<void> show(
    BuildContext context, {
    required BvdkkhRemoteConnection connection,
    required String peerHostname,
  }) {
    return showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => FileManagerDialog(
        connection: connection,
        peerHostname: peerHostname,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isMobile = ResponsiveUtils.isMobile(context);
    final initialPath =
        (connection.peerInfo?.platform.toLowerCase() == 'windows')
            ? r'C:\'
            : '/';

    return BlocProvider(
      create: (ctx) => FileTransferBloc(
        FileTransferService(connection),
        initialPath: initialPath,
      ),
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: isMobile
            ? const EdgeInsets.symmetric(horizontal: 8, vertical: 12)
            : const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Container(
          width: isMobile ? double.infinity : 960,
          height: isMobile ? double.infinity : 680,
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(isMobile ? 12 : 16),
            border: Border.all(color: colors.border),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.4),
                blurRadius: 30,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(isMobile ? 12 : 16),
            child: BlocConsumer<FileTransferBloc, FileTransferState>(
              listener: (context, state) {
                if (state.errorMessage != null &&
                    state.errorMessage!.isNotEmpty) {
                  AppToast.error(
                    context,
                    title: 'Lỗi truyền tệp',
                    description: state.errorMessage!,
                  );
                }
              },
              builder: (context, state) {
                return Column(
                  children: [
                    // Header
                    _buildHeader(context, state, colors),

                    // Active Transfers Progress Bar (if any)
                    if (state.activeTransfers.isNotEmpty)
                      _buildTransferProgressBar(state, colors),

                    // Address Bar & Tools
                    _buildAddressBar(context, state, colors),

                    // File List Content
                    Expanded(
                      child: _buildFileList(context, state, colors),
                    ),

                    // Footer Status Bar
                    _buildFooter(state, colors),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
      BuildContext context, FileTransferState state, AppColorPalette colors) {
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      child: Row(
        children: [
          Icon(Icons.folder_shared_rounded,
              color: colors.primary, size: 22),
          const SizedBox(width: 12),
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Quản lý tập tin từ xa (File Transfer)',
                style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.bold,
                    fontSize: 14),
              ),
              Text(
                'Máy đích: $peerHostname',
                style: TextStyle(color: colors.textMuted, fontSize: 11),
              ),
            ],
          ),
          const Spacer(),
          IconButton(
            icon: Icon(Icons.close_rounded, color: colors.textSecondary),
            tooltip: 'Đóng',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  Widget _buildTransferProgressBar(
      FileTransferState state, AppColorPalette colors) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: colors.primary.withValues(alpha: 0.1),
      child: Column(
        children: [
          for (final transfer in state.activeTransfers.values)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    transfer.isUpload
                        ? Icons.upload_rounded
                        : Icons.download_rounded,
                    size: 16,
                    color: colors.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '${transfer.isUpload ? "Đang tải lên: " : "Đang tải xuống: "} ${transfer.filename}',
                              style: TextStyle(
                                  color: colors.textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600),
                            ),
                            Text(
                              '${(transfer.percentage * 100).toStringAsFixed(1)}% (${_formatBytes(transfer.transferredBytes)} / ${_formatBytes(transfer.totalBytes)})',
                              style: TextStyle(
                                  color: colors.textSecondary, fontSize: 11),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        LinearProgressIndicator(
                          value: transfer.percentage,
                          backgroundColor: colors.border,
                          valueColor: AlwaysStoppedAnimation(colors.primary),
                          minHeight: 4,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAddressBar(
      BuildContext context, FileTransferState state, AppColorPalette colors) {
    final isMobile = ResponsiveUtils.isMobile(context);

    if (isMobile) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border(bottom: BorderSide(color: colors.border)),
        ),
        child: Column(
          children: [
            Row(
              children: [
                PopupMenuButton<String>(
                  tooltip: 'Chọn ổ đĩa',
                  icon: const Icon(Icons.storage_rounded, size: 20),
                  onSelected: (drive) => context
                      .read<FileTransferBloc>()
                      .add(FileTransferLoadDir(drive)),
                  color: colors.surface,
                  itemBuilder: (ctx) => [
                    const PopupMenuItem(
                        value: r'C:\', child: Text('Ổ đĩa C: (Hệ thống)')),
                    const PopupMenuItem(
                        value: r'D:\', child: Text('Ổ đĩa D: (Dữ liệu)')),
                    const PopupMenuItem(value: r'E:\', child: Text('Ổ đĩa E:')),
                    const PopupMenuItem(
                        value: '/', child: Text('Root (Linux/macOS) /')),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                  tooltip: 'Lên thư mục cha',
                  onPressed: () => context
                      .read<FileTransferBloc>()
                      .add(const FileTransferNavigateUp()),
                ),
                IconButton(
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                  tooltip: 'Làm mới',
                  onPressed: () => context
                      .read<FileTransferBloc>()
                      .add(const FileTransferRefresh()),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Container(
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                      color: colors.surfaceDark,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: colors.border),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.folder_open_rounded,
                            size: 14, color: Color(0xFF38BDF8)),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            state.currentPath,
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontFamily: 'monospace',
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 34,
                    child: TextField(
                      onChanged: (val) => context
                          .read<FileTransferBloc>()
                          .add(FileTransferSearchFilter(val)),
                      decoration: InputDecoration(
                        hintText: 'Tìm kiếm tệp...',
                        hintStyle:
                            TextStyle(color: colors.textMuted, fontSize: 12),
                        prefixIcon: const Icon(Icons.search_rounded, size: 16),
                        contentPadding: const EdgeInsets.symmetric(
                            vertical: 0, horizontal: 8),
                        filled: true,
                        fillColor: colors.surfaceDark,
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: colors.border)),
                        enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: colors.border)),
                      ),
                      style:
                          TextStyle(color: colors.textPrimary, fontSize: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                  tooltip: 'Tạo thư mục',
                  style: IconButton.styleFrom(
                    backgroundColor: colors.surfaceDark,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: BorderSide(color: colors.border),
                    ),
                  ),
                  onPressed: () => _showCreateFolderDialog(context),
                ),
                const SizedBox(width: 6),
                IconButton(
                  icon: const Icon(Icons.upload_file_rounded, size: 18),
                  tooltip: 'Tải tệp lên',
                  style: IconButton.styleFrom(
                    backgroundColor: colors.primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: () => _pickAndUploadFile(context),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border(bottom: BorderSide(color: colors.border)),
          ),
          child: Row(
            children: [
              // Quick Drive Selector
              PopupMenuButton<String>(
                tooltip: 'Chọn ổ đĩa nhanh',
                icon: const Icon(Icons.storage_rounded, size: 20),
                onSelected: (drive) => context
                    .read<FileTransferBloc>()
                    .add(FileTransferLoadDir(drive)),
                color: colors.surface,
                itemBuilder: (ctx) => [
                  const PopupMenuItem(
                      value: r'C:\', child: Text('Ổ đĩa C: (Hệ thống)')),
                  const PopupMenuItem(
                      value: r'D:\', child: Text('Ổ đĩa D: (Dữ liệu)')),
                  const PopupMenuItem(value: r'E:\', child: Text('Ổ đĩa E:')),
                  const PopupMenuItem(
                      value: '/', child: Text('Root (Linux/macOS) /')),
                ],
              ),

              // Navigate Up Button
              IconButton(
                icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                tooltip: 'Lên thư mục cha',
                onPressed: () => context
                    .read<FileTransferBloc>()
                    .add(const FileTransferNavigateUp()),
              ),

              // Refresh Button
              IconButton(
                icon: const Icon(Icons.refresh_rounded, size: 20),
                tooltip: 'Làm mới',
                onPressed: () => context
                    .read<FileTransferBloc>()
                    .add(const FileTransferRefresh()),
              ),

              const SizedBox(width: 8),

              // Path Input Field
              Expanded(
                child: Container(
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: colors.surfaceDark,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.folder_open_rounded,
                          size: 16, color: Color(0xFF38BDF8)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          state.currentPath,
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontFamily: 'monospace',
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(width: 8),

              // Search Box
              SizedBox(
                width: 160,
                height: 38,
                child: TextField(
                  onChanged: (val) => context
                      .read<FileTransferBloc>()
                      .add(FileTransferSearchFilter(val)),
                  decoration: InputDecoration(
                    hintText: 'Tìm kiếm...',
                    hintStyle: TextStyle(color: colors.textMuted, fontSize: 12),
                    prefixIcon: const Icon(Icons.search_rounded, size: 16),
                    contentPadding:
                        const EdgeInsets.symmetric(vertical: 0, horizontal: 8),
                    filled: true,
                    fillColor: colors.surfaceDark,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: colors.border)),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: colors.border)),
                  ),
                  style: TextStyle(color: colors.textPrimary, fontSize: 12),
                ),
              ),

              const SizedBox(width: 12),

              // New Folder Button
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: colors.surfaceDark,
                  foregroundColor: colors.textPrimary,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: BorderSide(color: colors.border)),
                ),
                icon: const Icon(Icons.create_new_folder_outlined, size: 16),
                label:
                    const Text('Tạo thư mục', style: TextStyle(fontSize: 12)),
                onPressed: () => _showCreateFolderDialog(context),
              ),

              const SizedBox(width: 8),

              // Upload File Button
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: colors.primary,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                icon: const Icon(Icons.upload_file_rounded, size: 16),
                label: const Text('Tải lên',
                    style:
                        TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                onPressed: () => _pickAndUploadFile(context),
              ),
            ],
          ),
        ),
        // Quick Access shortcuts toolbar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          decoration: BoxDecoration(
            color: colors.surfaceDark.withValues(alpha: 0.5),
            border: Border(bottom: BorderSide(color: colors.border)),
          ),
          child: Row(
            children: [
              Text('Lối tắt:',
                  style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 11,
                      fontWeight: FontWeight.w500)),
              const SizedBox(width: 8),
              _buildQuickFolderChip(context, Icons.desktop_windows_outlined,
                  'Desktop', r'C:\Users\Public\Desktop', colors),
              const SizedBox(width: 6),
              _buildQuickFolderChip(context, Icons.download_outlined,
                  'Downloads', r'C:\Users\Public\Downloads', colors),
              const SizedBox(width: 6),
              _buildQuickFolderChip(context, Icons.description_outlined,
                  'Documents', r'C:\Users\Public\Documents', colors),
              const SizedBox(width: 6),
              _buildQuickFolderChip(
                  context, Icons.storage_rounded, 'Ổ C:', r'C:\', colors),
              const SizedBox(width: 6),
              _buildQuickFolderChip(
                  context, Icons.storage_rounded, 'Ổ D:', r'D:\', colors),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildQuickFolderChip(BuildContext context, IconData icon,
      String label, String path, AppColorPalette colors) {
    return InkWell(
      onTap: () =>
          context.read<FileTransferBloc>().add(FileTransferLoadDir(path)),
      borderRadius: BorderRadius.circular(AppDesignTokens.radiusTag),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(AppDesignTokens.radiusTag),
          border: Border.all(color: colors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: colors.textSecondary),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 11,
                  fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFileList(
      BuildContext context, FileTransferState state, AppColorPalette colors) {
    final isMobile = ResponsiveUtils.isMobile(context);

    if (state.isLoading) {
      return const Center(
        child: CircularProgressIndicator(),
      );
    }

    final entries = state.filteredEntries;
    if (entries.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.folder_open_rounded, size: 48, color: colors.textMuted),
            const SizedBox(height: 12),
            Text(
              state.searchQuery.isNotEmpty
                  ? 'Không tìm thấy tập tin phù hợp'
                  : 'Thư mục trống',
              style: TextStyle(color: colors.textSecondary, fontSize: 14),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      itemCount: entries.length,
      separatorBuilder: (_, __) =>
          Divider(height: 1, color: colors.border.withValues(alpha: 0.5)),
      itemBuilder: (context, index) {
        final entry = entries[index];
        final isDir = entry.entryType == BvdkkhFileEntryType.dir ||
            entry.entryType == BvdkkhFileEntryType.dir ||
            entry.entryType == BvdkkhFileEntryType.symlink;

        return InkWell(
          onDoubleTap: () {
            if (isDir) {
              final separator = state.currentPath.contains('/') ? '/' : r'\';
              final cleanPath = state.currentPath.endsWith(separator)
                  ? state.currentPath
                  : '${state.currentPath}$separator';
              context
                  .read<FileTransferBloc>()
                  .add(FileTransferLoadDir('$cleanPath${entry.name}'));
            } else {
              // Trigger download on double click
              context
                  .read<FileTransferBloc>()
                  .add(FileTransferDownloadFile(entry));
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Row(
              children: [
                // File/Folder Icon
                _getFileIcon(entry, colors),
                const SizedBox(width: 12),

                // Name
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.name,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontWeight: isDir ? FontWeight.w500 : FontWeight.w400,
                          fontSize: 13,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (isMobile && !isDir) ...[
                        const SizedBox(height: 2),
                        Text(
                          '${_formatBytes(entry.size.toInt())} • ${_formatModifiedDate(entry.modifiedTime.toInt())}',
                          style: AppDesignTokens.mono(
                            colors.textSecondary,
                            size: 11,
                            weight: FontWeight.w400,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                if (!isMobile) ...[
                  // File Size
                  SizedBox(
                    width: 110,
                    child: Text(
                      isDir ? '--' : _formatBytes(entry.size.toInt()),
                      style: AppDesignTokens.mono(
                        colors.textSecondary,
                        size: 12,
                        weight: FontWeight.w400,
                      ),
                    ),
                  ),

                  // Modified Date
                  SizedBox(
                    width: 140,
                    child: Text(
                      _formatModifiedDate(entry.modifiedTime.toInt()),
                      style: TextStyle(color: colors.textMuted, fontSize: 11),
                    ),
                  ),
                ],

                // Action Buttons
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!isDir)
                      IconButton(
                        icon: const Icon(Icons.download_rounded, size: 18),
                        tooltip: 'Tải xuống',
                        color: colors.primary,
                        onPressed: () => context
                            .read<FileTransferBloc>()
                            .add(FileTransferDownloadFile(entry)),
                      ),
                    PopupMenuButton<String>(
                      icon: const Icon(Icons.more_vert_rounded, size: 18),
                      tooltip: 'Tùy chọn',
                      onSelected: (action) {
                        if (action == 'rename') {
                          _showRenameDialog(context, entry);
                        } else if (action == 'delete') {
                          _showDeleteConfirm(context, entry);
                        }
                      },
                      color: colors.surface,
                      itemBuilder: (ctx) => [
                        const PopupMenuItem(
                          value: 'rename',
                          child: Row(
                            children: [
                              Icon(Icons.drive_file_rename_outline_rounded,
                                  size: 16),
                              SizedBox(width: 8),
                              Text('Đổi tên'),
                            ],
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'delete',
                          child: Row(
                            children: [
                              Icon(Icons.delete_outline_rounded,
                                  size: 16, color: AppColors.danger),
                              SizedBox(width: 8),
                              Text('Xóa',
                                  style: TextStyle(color: AppColors.danger)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildFooter(FileTransferState state, AppColorPalette colors) {
    final dirs = state.entries
        .where((e) =>
            e.entryType == BvdkkhFileEntryType.dir || e.entryType == BvdkkhFileEntryType.dir)
        .length;
    final files = state.entries.length - dirs;
    final totalBytes =
        state.entries.fold<int>(0, (sum, e) => sum + e.size.toInt());

    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: colors.surfaceDark,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: Row(
        children: [
          Text(
            '$dirs thư mục, $files tập tin',
            style: TextStyle(color: colors.textSecondary, fontSize: 11),
          ),
          const Spacer(),
          Text(
            'Tổng dung lượng: ${_formatBytes(totalBytes)}',
            style: TextStyle(
                color: colors.textSecondary,
                fontSize: 11,
                fontWeight: FontWeight.w500,
                fontFeatures: AppDesignTokens.tabular),
          ),
        ],
      ),
    );
  }

  Widget _getFileIcon(BvdkkhFileEntry entry, AppColorPalette colors) {
    if (entry.entryType == BvdkkhFileEntryType.dir ||
        entry.entryType == BvdkkhFileEntryType.symlink) {
      return Icon(Icons.folder_rounded, color: colors.warning, size: 20);
    } else if (entry.entryType == BvdkkhFileEntryType.dir) {
      return Icon(Icons.storage_rounded, color: colors.info, size: 20);
    }

    final ext = entry.name.contains('.')
        ? entry.name.split('.').last.toLowerCase()
        : '';
    switch (ext) {
      case 'zip':
      case 'rar':
      case '7z':
      case 'tar':
      case 'gz':
        return Icon(Icons.folder_zip_rounded, color: colors.warning, size: 20);
      case 'png':
      case 'jpg':
      case 'jpeg':
      case 'gif':
      case 'webp':
      case 'svg':
        return Icon(Icons.image_outlined, color: colors.success, size: 20);
      case 'pdf':
        return Icon(Icons.picture_as_pdf_outlined,
            color: colors.danger, size: 20);
      case 'exe':
      case 'msi':
      case 'bat':
      case 'sh':
      case 'cmd':
        return Icon(Icons.terminal_rounded,
            color: colors.textPrimary, size: 20);
      case 'txt':
      case 'log':
      case 'md':
      case 'json':
      case 'xml':
        return Icon(Icons.description_outlined, color: colors.info, size: 20);
      default:
        return Icon(Icons.insert_drive_file_outlined,
            color: colors.textSecondary, size: 20);
    }
  }

  void _pickAndUploadFile(BuildContext context) async {
    try {
      final result = await FilePicker.pickFiles();
      if (result.isNotEmpty) {
        final file = result.first;
        final bytes = await file.readAsBytes();
        if (bytes.isNotEmpty) {
          if (!context.mounted) return;
          context.read<FileTransferBloc>().add(FileTransferUploadFile(
                filename: file.name,
                bytes: bytes,
              ));
        }
      }
    } catch (e) {
      if (context.mounted) {
        AppToast.error(context, title: 'Lỗi chọn tệp', description: '$e');
      }
    }
  }

  void _showCreateFolderDialog(BuildContext context) {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tạo thư mục mới'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
              labelText: 'Tên thư mục', hintText: 'New Folder'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Hủy')),
          ElevatedButton(
            onPressed: () {
              final name = controller.text.trim();
              if (name.isNotEmpty) {
                context
                    .read<FileTransferBloc>()
                    .add(FileTransferCreateDir(name));
                Navigator.of(ctx).pop();
              }
            },
            child: const Text('Tạo'),
          ),
        ],
      ),
    );
  }

  void _showRenameDialog(BuildContext context, BvdkkhFileEntry entry) {
    final controller = TextEditingController(text: entry.name);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Đổi tên tập tin/thư mục'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Tên mới'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Hủy')),
          ElevatedButton(
            onPressed: () {
              final newName = controller.text.trim();
              if (newName.isNotEmpty && newName != entry.name) {
                context.read<FileTransferBloc>().add(
                    FileTransferRenameEntry(entry: entry, newName: newName));
                Navigator.of(ctx).pop();
              }
            },
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
  }

  void _showDeleteConfirm(BuildContext context, BvdkkhFileEntry entry) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xác nhận xóa'),
        content: Text('Bạn có chắc chắn muốn xóa "${entry.name}"?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Hủy')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () {
              context
                  .read<FileTransferBloc>()
                  .add(FileTransferDeleteEntry(entry));
              Navigator.of(ctx).pop();
            },
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
    var i = 0;
    double size = bytes.toDouble();
    while (size >= 1024 && i < suffixes.length - 1) {
      size /= 1024;
      i++;
    }
    return '${size.toStringAsFixed(i == 0 ? 0 : 1)} ${suffixes[i]}';
  }

  String _formatModifiedDate(int timestamp) {
    if (timestamp <= 0) return '--';
    try {
      final date = DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
      return DateFormat('yyyy-MM-dd HH:mm').format(date);
    } catch (_) {
      return '--';
    }
  }
}

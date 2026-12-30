import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../providers/remote_file_transfer_provider.dart';

class RemoteFileTransferPane extends HookConsumerWidget {
  const RemoteFileTransferPane({super.key, required this.targetDeviceCode});

  final String targetDeviceCode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ft = ref.watch(remoteFileTransferProvider);
    final p = context.palette;
    final pathCtrl = useTextEditingController(text: ft.currentPath);

    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref
            .read(remoteFileTransferProvider.notifier)
            .listDir(targetDeviceCode: targetDeviceCode);
      });
      return null;
    }, [targetDeviceCode]);

    useEffect(() {
      if (pathCtrl.text != ft.currentPath) {
        pathCtrl.text = ft.currentPath;
      }
      return null;
    }, [ft.currentPath]);

    return Container(
      width: 340,
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(left: BorderSide(color: p.border)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                const Icon(Icons.folder_copy_outlined, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Truyền tệp tin',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: p.inkPrimary,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Tải lên tệp',
                  icon: const Icon(Icons.upload_file_outlined, size: 18),
                  onPressed: () async {
                    final picked = await openFile();
                    if (picked == null) return;
                    ref
                        .read(remoteFileTransferProvider.notifier)
                        .uploadFile(
                          targetDeviceCode: targetDeviceCode,
                          localPath: picked.path,
                          remoteDir: ft.currentPath.isEmpty
                              ? 'C:\\'
                              : ft.currentPath,
                        );
                  },
                ),
                IconButton(
                  tooltip: 'Làm mới',
                  icon: const Icon(Icons.refresh, size: 18),
                  onPressed: () => ref
                      .read(remoteFileTransferProvider.notifier)
                      .listDir(
                        targetDeviceCode: targetDeviceCode,
                        path: pathCtrl.text,
                      ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: TextField(
              controller: pathCtrl,
              decoration: const InputDecoration(
                isDense: true,
                hintText: 'Đường dẫn máy đích (vd: C:\\)',
              ),
              onSubmitted: (v) => ref
                  .read(remoteFileTransferProvider.notifier)
                  .listDir(targetDeviceCode: targetDeviceCode, path: v),
            ),
          ),
          if (ft.error != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                ft.error!,
                style: TextStyle(color: p.crimsonInk, fontSize: 12),
              ),
            ),
          const SizedBox(height: 6),
          Expanded(
            child: ft.loading
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    itemCount: ft.entries.length,
                    itemBuilder: (_, idx) {
                      final e = ft.entries[idx];
                      return ListTile(
                        dense: true,
                        leading: Icon(
                          e.isDir
                              ? Icons.folder_outlined
                              : Icons.insert_drive_file_outlined,
                          size: 18,
                        ),
                        title: Text(
                          e.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: e.isDir ? null : Text('${e.size} B'),
                        onTap: e.isDir
                            ? () {
                                final nextPath = ft.currentPath.isEmpty
                                    ? e.name
                                    : '${ft.currentPath}\\${e.name}';
                                ref
                                    .read(remoteFileTransferProvider.notifier)
                                    .listDir(
                                      targetDeviceCode: targetDeviceCode,
                                      path: nextPath,
                                    );
                              }
                            : null,
                      );
                    },
                  ),
          ),
          if (ft.transfers.isNotEmpty)
            Container(
              constraints: const BoxConstraints(maxHeight: 140),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: p.border)),
              ),
              child: ListView(
                padding: const EdgeInsets.all(8),
                children: ft.transfers.values.map((t) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '#${t.transferId} (${t.direction})',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            if (!t.done && t.error == null)
                              IconButton(
                                iconSize: 16,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                icon: const Icon(Icons.close),
                                onPressed: () => ref
                                    .read(remoteFileTransferProvider.notifier)
                                    .cancelTransfer(
                                      targetDeviceCode: targetDeviceCode,
                                      transferId: t.transferId,
                                    ),
                              ),
                          ],
                        ),
                        LinearProgressIndicator(value: t.progress),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
        ],
      ),
    );
  }
}

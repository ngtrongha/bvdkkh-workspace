import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../providers/local_host_provider.dart';

class IncomingSessionPanel extends HookConsumerWidget {
  const IncomingSessionPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(
      localHostProvider.select((s) => s.incomingSessions),
    );
    final chatCtrl = useTextEditingController();

    if (sessions.isEmpty) return const SizedBox.shrink();

    final p = context.palette;
    final hostCtrl = ref.read(localHostProvider.notifier);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final s in sessions) ...[
            Builder(
              builder: (_) {
                final primaryName = s.callerName.isNotEmpty
                    ? s.callerName
                    : (s.callerHostname.isNotEmpty
                          ? s.callerHostname
                          : s.callerDeviceCode);
                final details = <String>[
                  if (s.peerIp.isNotEmpty) 'IP: ${s.peerIp}',
                  if (s.callerDeviceCode.isNotEmpty)
                    'ID: ${s.callerDeviceCode}',
                  if (s.sessionMode == 'file_transfer')
                    'Truyền tệp'
                  else if (s.sessionMode == 'view_only')
                    'Chỉ xem'
                  else if (s.sessionMode.isNotEmpty)
                    'Điều khiển',
                ];
                final headline = s.isPriority && s.isActive
                    ? 'Kết nối ưu tiên: $primaryName'
                    : (s.isActive
                          ? 'Đang được hỗ trợ bởi $primaryName'
                          : 'Yêu cầu kết nối từ $primaryName');

                return Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: s.isActive ? AppTheme.leafGreen : p.amberDot,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                headline,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: p.inkPrimary,
                                ),
                              ),
                              if (details.isNotEmpty)
                                Text(
                                  details.join(' · '),
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: p.inkSecondary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (!s.isActive)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FilledButton(
                            onPressed: () =>
                                hostCtrl.acceptIncoming(s.sessionId),
                            child: const Text('Chấp nhận'),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: () =>
                                hostCtrl.rejectIncoming(s.sessionId),
                            child: const Text('Từ chối'),
                          ),
                        ],
                      )
                    else if (!s.isPriority)
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          FilterChip(
                            label: const Text('Chuột/Phím'),
                            selected: s.allowInput,
                            onSelected: (v) =>
                                hostCtrl.setIncomingPermissions(
                                  sessionId: s.sessionId,
                                  allowInput: v,
                                ),
                          ),
                          FilterChip(
                            label: const Text('Clipboard'),
                            selected: s.allowClipboard,
                            onSelected: (v) =>
                                hostCtrl.setIncomingPermissions(
                                  sessionId: s.sessionId,
                                  allowClipboard: v,
                                ),
                          ),
                          FilterChip(
                            label: const Text('Âm thanh'),
                            selected: s.allowAudio,
                            onSelected: (v) =>
                                hostCtrl.setIncomingPermissions(
                                  sessionId: s.sessionId,
                                  allowAudio: v,
                                ),
                          ),
                          FilterChip(
                            label: const Text('Tệp'),
                            selected: s.allowFileTransfer,
                            onSelected: (v) =>
                                hostCtrl.setIncomingPermissions(
                                  sessionId: s.sessionId,
                                  allowFileTransfer: v,
                                ),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: p.crimsonInk,
                            ),
                            onPressed: () =>
                                hostCtrl.disconnectIncoming(s.sessionId),
                            child: const Text('Ngắt phiên'),
                          ),
                        ],
                      ),
                  ],
                );
              },
            ),
            if (s.isActive && !s.isPriority) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: chatCtrl,
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: 'Gửi tin nhắn nhanh cho kỹ thuật viên',
                      ),
                      onSubmitted: (v) {
                        if (hostCtrl.sendIncomingChat(s.sessionId, v)) {
                          chatCtrl.clear();
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () {
                      if (hostCtrl.sendIncomingChat(
                        s.sessionId,
                        chatCtrl.text,
                      )) {
                        chatCtrl.clear();
                      }
                    },
                    child: const Text('Gửi'),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}

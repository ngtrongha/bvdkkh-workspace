import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/responsive_utils.dart';
import '../bloc/remote_session_bloc.dart';
import '../bloc/remote_session_event.dart';
import '../bloc/remote_session_state.dart';

class ChatPanel extends StatefulWidget {
  final VoidCallback onClose;

  const ChatPanel({super.key, required this.onClose});

  @override
  State<ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends State<ChatPanel> {
  final TextEditingController _msgController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _msgController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _sendMessage() {
    final text = _msgController.text.trim();
    if (text.isNotEmpty) {
      context.read<RemoteSessionBloc>().add(RemoteSessionSendChat(text));
      _msgController.clear();
      Future.delayed(const Duration(milliseconds: 100), () {
        if (_scrollController.hasClients) {
          _scrollController.animateTo(
            _scrollController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final timeFormat = DateFormat('HH:mm');
    final isMobile = ResponsiveUtils.isMobile(context);

    return Container(
      width: isMobile ? double.infinity : 320,
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(
          left: isMobile
              ? BorderSide.none
              : BorderSide(color: colors.border, width: 1),
        ),
      ),
      child: Column(
        children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh,
              border: Border(bottom: BorderSide(color: colors.border)),
            ),
            child: Row(
              children: [
                Icon(Icons.chat_bubble_outline_rounded,
                    color: colors.primary, size: 18),
                const SizedBox(width: 8),
                Text(
                  'Trò chuyện trực tiếp',
                  style: TextStyle(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.bold,
                      fontSize: 14),
                ),
                const Spacer(),
                IconButton(
                  icon: Icon(Icons.close_rounded,
                      color: colors.textSecondary, size: 18),
                  tooltip: 'Đóng',
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),

          // Message list
          Expanded(
            child: BlocBuilder<RemoteSessionBloc, RemoteSessionState>(
              builder: (context, state) {
                final messages = state.chatMessages;
                if (messages.isEmpty) {
                  return Center(
                    child: Text(
                      'Chưa có tin nhắn nào',
                      style: TextStyle(color: colors.textMuted, fontSize: 13),
                    ),
                  );
                }

                return ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.all(12),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final msg = messages[index];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Align(
                        alignment: msg.isSelf
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 240),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: msg.isSelf
                                ? colors.primary
                                : colors.surfaceDark,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color:
                                  msg.isSelf ? colors.primary : colors.border,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    msg.sender,
                                    style: TextStyle(
                                      color: msg.isSelf
                                          ? colors.primaryButtonText
                                              .withValues(alpha: 0.9)
                                          : colors.primary,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    timeFormat.format(msg.timestamp),
                                    style: TextStyle(
                                      color: msg.isSelf
                                          ? colors.primaryButtonText
                                              .withValues(alpha: 0.7)
                                          : colors.textMuted,
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                msg.text,
                                style: TextStyle(
                                  color: msg.isSelf
                                      ? colors.primaryButtonText
                                      : colors.textPrimary,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),

          // Message input bar
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh,
              border: Border(top: BorderSide(color: colors.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _msgController,
                    style: TextStyle(color: colors.textPrimary, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'Nhập tin nhắn...',
                      hintStyle:
                          TextStyle(color: colors.textMuted, fontSize: 13),
                      filled: true,
                      fillColor: colors.surfaceDark,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: colors.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: colors.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: colors.primary, width: 2),
                      ),
                    ),
                    onSubmitted: (_) => _sendMessage(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon:
                      Icon(Icons.send_rounded, color: colors.primary, size: 20),
                  onPressed: _sendMessage,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

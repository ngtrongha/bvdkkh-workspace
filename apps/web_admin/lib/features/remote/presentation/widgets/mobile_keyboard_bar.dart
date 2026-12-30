import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/protocol/bvdkkh_remote_protocol.dart';
import '../bloc/remote_session_bloc.dart';
import '../bloc/remote_session_event.dart';
import '../bloc/remote_session_state.dart';

/// Comprehensive Mobile Keyboard & PC Function Bar for Web Client.
class MobileKeyboardBar extends StatefulWidget {
  final VoidCallback? onClose;

  const MobileKeyboardBar({super.key, this.onClose});

  @override
  State<MobileKeyboardBar> createState() => _MobileKeyboardBarState();
}

class _MobileKeyboardBarState extends State<MobileKeyboardBar> {
  final TextEditingController _quickTextController = TextEditingController();
  final FocusNode _softKeyboardFocusNode = FocusNode();
  final TextEditingController _hiddenInputController =
      TextEditingController(text: '1' * 256);

  bool _isCtrlActive = false;
  bool _isAltActive = false;
  bool _isShiftActive = false;
  bool _isWinActive = false;
  bool _isDragLocked = false;
  bool _isSoftKeyboardEnabled = false;
  bool _showQuickInput = true;
  String _lastBuffer = '1' * 256;

  int _activeTabIndex =
      0; // 0: Mouse/Trackpad, 1: Numpad, 2: Navigation/PC, 3: Shortcuts/F1-F12

  @override
  void dispose() {
    _quickTextController.dispose();
    _hiddenInputController.dispose();
    _softKeyboardFocusNode.dispose();
    super.dispose();
  }

  List<BvdkkhControlKey> _getActiveModifiers() {
    final list = <BvdkkhControlKey>[];
    if (_isCtrlActive) list.add(BvdkkhControlKey.control);
    if (_isAltActive) list.add(BvdkkhControlKey.alt);
    if (_isShiftActive) list.add(BvdkkhControlKey.shift);
    if (_isWinActive) list.add(BvdkkhControlKey.meta);
    return list;
  }

  void _sendControlKey(BvdkkhControlKey key) {
    final modifiers = _getActiveModifiers();
    context.read<RemoteSessionBloc>().add(
          RemoteSessionSendControlKey(
            key,
            singlePress: true,
            modifiers: modifiers.isNotEmpty ? modifiers : null,
          ),
        );

    // Auto-release one-shot modifiers after single key press (if any)
    if (_isCtrlActive || _isAltActive || _isShiftActive || _isWinActive) {
      setState(() {
        _isCtrlActive = false;
        _isAltActive = false;
        _isShiftActive = false;
        _isWinActive = false;
      });
    }
  }

  void _sendChar(String char) {
    if (char.isEmpty) return;
    context.read<RemoteSessionBloc>().add(
          RemoteSessionSendChar(
            char.codeUnitAt(0),
            modifiers: _getActiveModifiers(),
          ),
        );
  }

  void _sendShortcut(String shortcut) {
    context.read<RemoteSessionBloc>().add(RemoteSessionSendShortcut(shortcut));
  }

  void _sendMouseClick(int button) {
    context.read<RemoteSessionBloc>().add(
          RemoteSessionSendMouseClick(
            button: button,
            modifiers: _getActiveModifiers(),
          ),
        );
  }

  void _sendMouseWheel(int scrollY) {
    context.read<RemoteSessionBloc>().add(
          RemoteSessionSendMouseWheelDelta(
            deltaY: scrollY,
            modifiers: _getActiveModifiers(),
          ),
        );
  }

  void _toggleDragLock() {
    setState(() {
      _isDragLocked = !_isDragLocked;
    });
    final bloc = context.read<RemoteSessionBloc>();
    if (_isDragLocked) {
      bloc.add(RemoteSessionSendMouse(
        mask: (1 << 3) | 1, // Left DOWN
        x: 0,
        y: 0,
        modifiers: _getActiveModifiers(),
      ));
      AppToast.info(
        context,
        title: 'Khóa chuột trái',
        description: 'Chuột trái đang được giữ để kéo thả / bôi đen văn bản',
      );
    } else {
      bloc.add(RemoteSessionSendMouse(
        mask: (1 << 3) | 2, // Left UP
        x: 0,
        y: 0,
        modifiers: _getActiveModifiers(),
      ));
    }
  }

  void _sendDoubleClick() {
    final bloc = context.read<RemoteSessionBloc>();
    final mods = _getActiveModifiers();
    bloc.add(RemoteSessionSendMouseClick(button: 1, modifiers: mods));
    Future.delayed(const Duration(milliseconds: 50), () {
      bloc.add(RemoteSessionSendMouseClick(button: 1, modifiers: mods));
    });
  }

  void _handleQuickTextSubmit({bool pasteDirectly = true}) {
    final text = _quickTextController.text;
    if (text.isEmpty) return;

    if (pasteDirectly) {
      context.read<RemoteSessionBloc>().add(RemoteSessionPasteText(text));
      AppToast.success(
        context,
        title: 'Đã gửi & dán',
        description: 'Đã dán văn bản vào vị trí con trỏ máy trạm',
      );
    } else {
      context.read<RemoteSessionBloc>().add(RemoteSessionSendClipboard(text));
      AppToast.info(
        context,
        title: 'Đã gửi vào Clipboard',
        description: 'Văn bản đã được sao chép vào bộ nhớ tạm máy từ xa',
      );
    }
    _quickTextController.clear();
  }

  void _toggleSoftKeyboard() {
    setState(() {
      _isSoftKeyboardEnabled = !_isSoftKeyboardEnabled;
    });

    if (_isSoftKeyboardEnabled) {
      _lastBuffer = '1' * 256;
      _hiddenInputController.text = _lastBuffer;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _softKeyboardFocusNode.requestFocus();
      });
    } else {
      _softKeyboardFocusNode.unfocus();
    }
  }

  void _handleSoftKeyboardInput(String newValue) {
    if (!_isSoftKeyboardEnabled) return;

    final oldValue = _lastBuffer;
    _lastBuffer = newValue;

    if (newValue.length < oldValue.length) {
      // User pressed Backspace on soft keyboard
      _sendControlKey(BvdkkhControlKey.backspace);
    } else if (newValue.length > oldValue.length) {
      // New character or pasted string
      final addedStr = newValue.substring(oldValue.length);
      if (addedStr == '\n') {
        _sendControlKey(BvdkkhControlKey.enter);
      } else if (addedStr == ' ') {
        _sendControlKey(BvdkkhControlKey.space);
      } else if (addedStr.length == 1) {
        final code = addedStr.codeUnitAt(0);
        context.read<RemoteSessionBloc>().add(RemoteSessionSendChar(
              code,
              modifiers: _getActiveModifiers(),
            ));
      } else {
        // Multi-character input or mobile auto-complete word
        context.read<RemoteSessionBloc>().add(RemoteSessionPasteText(addedStr));
      }
    }

    // Reset buffer when length gets too short or too long
    if (newValue.length < 50 || newValue.length > 500) {
      _lastBuffer = '1' * 256;
      _hiddenInputController.text = _lastBuffer;
      _hiddenInputController.selection = TextSelection.fromPosition(
        TextPosition(offset: _lastBuffer.length),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return BlocBuilder<RemoteSessionBloc, RemoteSessionState>(
      builder: (context, state) {
        return Container(
          decoration: BoxDecoration(
            color: colors.surface.withValues(alpha: 0.96),
            border: Border(top: BorderSide(color: colors.border, width: 1.2)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 16,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Hidden EditableText for Native Soft Keyboard capture
              if (_isSoftKeyboardEnabled)
                SizedBox(
                  width: 1,
                  height: 1,
                  child: Opacity(
                    opacity: 0.01,
                    child: TextField(
                      focusNode: _softKeyboardFocusNode,
                      controller: _hiddenInputController,
                      autofocus: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      keyboardType: TextInputType.multiline,
                      maxLines: null,
                      onChanged: _handleSoftKeyboardInput,
                    ),
                  ),
                ),

              // Header Bar (Soft keyboard toggle + Quick input toggle + Close button)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: colors.surfaceDark,
                  border: Border(
                      bottom: BorderSide(color: colors.border, width: 0.8)),
                ),
                child: Row(
                  children: [
                    // Soft Keyboard Toggle Button
                    InkWell(
                      onTap: _toggleSoftKeyboard,
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: _isSoftKeyboardEnabled
                              ? colors.primary.withValues(alpha: 0.2)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: _isSoftKeyboardEnabled
                                ? colors.primary
                                : colors.border,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.keyboard_outlined,
                              size: 14,
                              color: _isSoftKeyboardEnabled
                                  ? colors.primary
                                  : colors.textSecondary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _isSoftKeyboardEnabled
                                  ? 'Bàn phím ảo: BẬT'
                                  : 'Bàn phím ảo: TẮT',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: _isSoftKeyboardEnabled
                                    ? colors.primary
                                    : colors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),

                    // Quick Input Mode Toggle
                    InkWell(
                      onTap: () =>
                          setState(() => _showQuickInput = !_showQuickInput),
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: _showQuickInput
                              ? colors.primary.withValues(alpha: 0.1)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _showQuickInput
                                  ? Icons.text_fields_rounded
                                  : Icons.tune_rounded,
                              size: 14,
                              color: _showQuickInput
                                  ? colors.primary
                                  : colors.textSecondary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _showQuickInput ? 'Gõ chữ & Dán' : 'Ẩn thanh gõ',
                              style: TextStyle(
                                fontSize: 11,
                                color: _showQuickInput
                                    ? colors.primary
                                    : colors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    const Spacer(),

                    // Close / Minimize button
                    IconButton(
                      icon: const Icon(Icons.keyboard_arrow_down_rounded,
                          size: 20),
                      tooltip: 'Thu gọn bàn phím',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      color: colors.textSecondary,
                      onPressed: () {
                        if (_isSoftKeyboardEnabled) {
                          _toggleSoftKeyboard();
                        }
                        widget.onClose?.call();
                      },
                    ),
                  ],
                ),
              ),

              // 1. Quick Text & Vietnamese Input Area (Optional)
              if (_showQuickInput)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 36,
                          child: TextField(
                            controller: _quickTextController,
                            style: TextStyle(
                                fontSize: 13, color: colors.textPrimary),
                            decoration: InputDecoration(
                              hintText: 'Gõ tiếng Việt / lệnh / mật khẩu...',
                              hintStyle: TextStyle(
                                  fontSize: 12, color: colors.textSecondary),
                              contentPadding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              filled: true,
                              fillColor: colors.surfaceDark,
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
                                borderSide: BorderSide(
                                    color: colors.primary, width: 1.5),
                              ),
                              suffixIcon: _quickTextController.text.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(Icons.clear, size: 14),
                                      onPressed: () => setState(
                                          () => _quickTextController.clear()),
                                    )
                                  : null,
                            ),
                            onSubmitted: (_) => _handleQuickTextSubmit(),
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),

                      // Send & Paste Button
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: colors.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          minimumSize: const Size(0, 36),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        icon: const Icon(Icons.send_rounded, size: 14),
                        label: const Text('Dán',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.bold)),
                        onPressed: _quickTextController.text.trim().isNotEmpty
                            ? () => _handleQuickTextSubmit(pasteDirectly: true)
                            : null,
                      ),
                    ],
                  ),
                ),

              // 2. Category Tabs Bar
              Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                child: Row(
                  children: [
                    _buildTabButton(0, Icons.mouse_outlined, 'Chuột', colors),
                    const SizedBox(width: 4),
                    _buildTabButton(
                        1, Icons.dialpad_rounded, 'Bàn phím số', colors),
                    const SizedBox(width: 4),
                    _buildTabButton(
                        2, Icons.keyboard_outlined, 'Điều hướng', colors),
                    const SizedBox(width: 4),
                    _buildTabButton(
                        3, Icons.bolt_rounded, 'Phím tắt', colors),
                  ],
                ),
              ),

              // 3. Tab Content Area
              Container(
                height: 48,
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: _buildActiveTabContent(state, colors),
              ),
              const SizedBox(height: 4),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTabButton(
      int index, IconData icon, String label, AppColorPalette colors) {
    final isSelected = _activeTabIndex == index;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _activeTabIndex = index),
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusTag),
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: isSelected
                ? colors.primary.withValues(alpha: 0.12)
                : colors.surfaceDark,
            borderRadius: BorderRadius.circular(AppDesignTokens.radiusTag),
            border: Border.all(
              color: isSelected ? colors.primary : colors.border,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 13,
                color: isSelected ? colors.primary : colors.textSecondary,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: isSelected ? FontWeight.w500 : FontWeight.w400,
                    color: isSelected ? colors.primary : colors.textSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActiveTabContent(
      RemoteSessionState state, AppColorPalette colors) {
    switch (_activeTabIndex) {
      case 0:
        return _buildMouseTab(state, colors);
      case 1:
        return _buildNumpadTab(colors);
      case 2:
        return _buildNavigationTab(colors);
      case 3:
      default:
        return _buildShortcutsTab(colors);
    }
  }

  // --- Tab 0: Mouse & Trackpad Controls ---
  Widget _buildMouseTab(RemoteSessionState state, AppColorPalette colors) {
    final isTrackpad = state.isTrackpadMode;

    return ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      children: [
        // Mode Switch: Direct Touch vs Trackpad
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: InkWell(
            onTap: () {
              final newMode = isTrackpad ? 'direct' : 'trackpad';
              context
                  .read<RemoteSessionBloc>()
                  .add(RemoteSessionSetInputMode(newMode));
              AppToast.info(
                context,
                title: isTrackpad ? 'Chế độ Chạm trực tiếp' : 'Chế độ Touchpad',
                description: isTrackpad
                    ? 'Chạm trực tiếp vào vị trí cần click'
                    : 'Rê ngón tay để di chuyển chuột tương đối',
              );
            },
            borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: isTrackpad
                    ? colors.primary
                    : colors.primary.withValues(alpha: 0.12),
                borderRadius:
                    BorderRadius.circular(AppDesignTokens.radiusControl),
                border: Border.all(
                  color: colors.primary,
                  width: 1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isTrackpad
                        ? Icons.touch_app_rounded
                        : Icons.ads_click_rounded,
                    size: 14,
                    color: isTrackpad
                        ? colors.primaryButtonText
                        : colors.primary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    isTrackpad ? 'Chế độ: Touchpad' : 'Chế độ: Chạm',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: isTrackpad
                          ? colors.primaryButtonText
                          : colors.primary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        const VerticalDivider(width: 8, thickness: 1, indent: 4, endIndent: 4),

        _buildMouseButton(
          label: 'Trái',
          icon: Icons.mouse_rounded,
          colors: colors,
          onTap: () => _sendMouseClick(1),
        ),
        _buildMouseButton(
          label: 'Phải',
          icon: Icons.mouse_outlined,
          colors: colors,
          onTap: () => _sendMouseClick(2),
        ),
        _buildMouseButton(
          label: 'Giữa',
          colors: colors,
          onTap: () => _sendMouseClick(4),
        ),
        _buildMouseButton(
          label: _isDragLocked ? 'Đang khóa kéo' : 'Khóa kéo',
          icon: _isDragLocked ? Icons.lock_rounded : Icons.lock_open_rounded,
          isActive: _isDragLocked,
          isWarning: true,
          colors: colors,
          onTap: _toggleDragLock,
        ),
        _buildMouseButton(
          label: '2x Click',
          colors: colors,
          onTap: _sendDoubleClick,
        ),
        _buildMouseButton(
          label: '▲ Cuộn lên',
          colors: colors,
          onTap: () => _sendMouseWheel(1),
        ),
        _buildMouseButton(
          label: '▼ Cuộn xuống',
          colors: colors,
          onTap: () => _sendMouseWheel(-1),
        ),
      ],
    );
  }

  // --- Tab 1: Numeric Keypad (Numpad) ---
  Widget _buildNumpadTab(AppColorPalette colors) {
    const numKeys = [
      '1',
      '2',
      '3',
      '4',
      '5',
      '6',
      '7',
      '8',
      '9',
      '0',
      '.',
      ',',
      '/',
      '*',
      '-',
      '+',
      '=',
    ];

    return ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      children: [
        for (final k in numKeys)
          _buildKeyButton(
            label: k,
            colors: colors,
            isPrimary: k == '0',
            onTap: () => _sendChar(k),
          ),
        _buildKeyButton(
          label: 'Xóa',
          icon: Icons.backspace_outlined,
          colors: colors,
          onTap: () => _sendControlKey(BvdkkhControlKey.backspace),
        ),
        _buildKeyButton(
          label: 'Tab',
          icon: Icons.keyboard_tab_rounded,
          colors: colors,
          onTap: () => _sendControlKey(BvdkkhControlKey.tab),
        ),
        _buildKeyButton(
          label: 'Enter',
          icon: Icons.keyboard_return_rounded,
          colors: colors,
          isPrimary: true,
          onTap: () => _sendControlKey(BvdkkhControlKey.enter),
        ),
      ],
    );
  }

  // --- Tab 2: Navigation & Standard PC Keys ---
  Widget _buildNavigationTab(AppColorPalette colors) {
    return ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      children: [
        // Modifier Keys
        _buildModifierKey(
          label: 'Ctrl',
          isActive: _isCtrlActive,
          colors: colors,
          onTap: () => setState(() => _isCtrlActive = !_isCtrlActive),
        ),
        _buildModifierKey(
          label: 'Alt',
          isActive: _isAltActive,
          colors: colors,
          onTap: () => setState(() => _isAltActive = !_isAltActive),
        ),
        _buildModifierKey(
          label: 'Shift',
          isActive: _isShiftActive,
          colors: colors,
          onTap: () => setState(() => _isShiftActive = !_isShiftActive),
        ),
        _buildModifierKey(
          label: 'Win',
          isActive: _isWinActive,
          colors: colors,
          onTap: () => setState(() => _isWinActive = !_isWinActive),
        ),

        const VerticalDivider(width: 8, thickness: 1, indent: 4, endIndent: 4),

        // Arrow Navigation Keys
        _buildKeyButton(
          label: 'Trái',
          icon: Icons.arrow_back_rounded,
          colors: colors,
          onTap: () => _sendControlKey(BvdkkhControlKey.leftArrow),
        ),
        _buildKeyButton(
          label: 'Lên',
          icon: Icons.arrow_upward_rounded,
          colors: colors,
          onTap: () => _sendControlKey(BvdkkhControlKey.upArrow),
        ),
        _buildKeyButton(
          label: 'Xuống',
          icon: Icons.arrow_downward_rounded,
          colors: colors,
          onTap: () => _sendControlKey(BvdkkhControlKey.downArrow),
        ),
        _buildKeyButton(
          label: 'Phải',
          icon: Icons.arrow_forward_rounded,
          colors: colors,
          onTap: () => _sendControlKey(BvdkkhControlKey.rightArrow),
        ),

        const VerticalDivider(width: 8, thickness: 1, indent: 4, endIndent: 4),

        // PC Functional Keys
        _buildKeyButton(
          label: 'Esc',
          colors: colors,
          onTap: () => _sendControlKey(BvdkkhControlKey.escape),
        ),
        _buildKeyButton(
          label: 'Tab',
          icon: Icons.keyboard_tab_rounded,
          colors: colors,
          onTap: () => _sendControlKey(BvdkkhControlKey.tab),
        ),
        _buildKeyButton(
          label: 'Enter',
          icon: Icons.keyboard_return_rounded,
          colors: colors,
          isPrimary: true,
          onTap: () => _sendControlKey(BvdkkhControlKey.enter),
        ),
        _buildKeyButton(
          label: 'Back',
          icon: Icons.backspace_outlined,
          colors: colors,
          onTap: () => _sendControlKey(BvdkkhControlKey.backspace),
        ),
        _buildKeyButton(
          label: 'Del',
          colors: colors,
          onTap: () => _sendControlKey(BvdkkhControlKey.delete),
        ),
        _buildKeyButton(
          label: 'Space',
          colors: colors,
          onTap: () => _sendControlKey(BvdkkhControlKey.space),
        ),
        _buildKeyButton(
          label: 'Home',
          colors: colors,
          onTap: () => _sendControlKey(BvdkkhControlKey.home),
        ),
        _buildKeyButton(
          label: 'End',
          colors: colors,
          onTap: () => _sendControlKey(BvdkkhControlKey.end),
        ),
        _buildKeyButton(
          label: 'PgUp',
          colors: colors,
          onTap: () => _sendControlKey(BvdkkhControlKey.pageUp),
        ),
        _buildKeyButton(
          label: 'PgDn',
          colors: colors,
          onTap: () => _sendControlKey(BvdkkhControlKey.pageDown),
        ),
        _buildKeyButton(
          label: 'Insert',
          colors: colors,
          onTap: () => _sendControlKey(BvdkkhControlKey.insert),
        ),
        _buildKeyButton(
          label: 'PrtSc',
          colors: colors,
          onTap: () => _sendShortcut('win_shift_s'),
        ),
      ],
    );
  }

  // --- Tab 3: Shortcuts & Function Keys (F1-F12) ---
  Widget _buildShortcutsTab(AppColorPalette colors) {
    const fKeys = [
      BvdkkhControlKey.f1,
      BvdkkhControlKey.f2,
      BvdkkhControlKey.f3,
      BvdkkhControlKey.f4,
      BvdkkhControlKey.f5,
      BvdkkhControlKey.f6,
      BvdkkhControlKey.f7,
      BvdkkhControlKey.f8,
      BvdkkhControlKey.f9,
      BvdkkhControlKey.f10,
      BvdkkhControlKey.f11,
      BvdkkhControlKey.f12,
    ];

    return ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      children: [
        // F1 - F12
        for (int i = 0; i < fKeys.length; i++)
          _buildKeyButton(
            label: 'F${i + 1}',
            colors: colors,
            onTap: () => _sendControlKey(fKeys[i]),
          ),

        const VerticalDivider(width: 8, thickness: 1, indent: 4, endIndent: 4),

        // Fast Desktop Shortcuts
        _buildKeyButton(
          label: 'Ctrl+C',
          colors: colors,
          onTap: () => _sendShortcut('ctrl_c'),
        ),
        _buildKeyButton(
          label: 'Ctrl+V',
          colors: colors,
          onTap: () => _sendShortcut('ctrl_v'),
        ),
        _buildKeyButton(
          label: 'Ctrl+X',
          colors: colors,
          onTap: () => _sendShortcut('ctrl_x'),
        ),
        _buildKeyButton(
          label: 'Ctrl+Z',
          colors: colors,
          onTap: () => _sendShortcut('ctrl_z'),
        ),
        _buildKeyButton(
          label: 'Ctrl+A',
          colors: colors,
          onTap: () => _sendShortcut('ctrl_a'),
        ),
        _buildKeyButton(
          label: 'Ctrl+S',
          colors: colors,
          onTap: () => _sendShortcut('ctrl_s'),
        ),
        _buildKeyButton(
          label: 'Win+D',
          colors: colors,
          onTap: () => _sendShortcut('win_d'),
        ),
        _buildKeyButton(
          label: 'Win+E',
          colors: colors,
          onTap: () => _sendShortcut('win_e'),
        ),
        _buildKeyButton(
          label: 'Win+R',
          colors: colors,
          onTap: () => _sendShortcut('win_r'),
        ),
        _buildKeyButton(
          label: 'Win+L',
          colors: colors,
          onTap: () => _sendShortcut('lock_screen'),
        ),
        _buildKeyButton(
          label: 'Alt+Tab',
          colors: colors,
          onTap: () => _sendShortcut('alt_tab'),
        ),
        _buildKeyButton(
          label: 'Alt+F4',
          colors: colors,
          onTap: () => _sendShortcut('alt_f4'),
        ),
        _buildKeyButton(
          label: 'Ctrl+Alt+Del',
          colors: colors,
          textColor: const Color(0xFFEF4444),
          onTap: () => context
              .read<RemoteSessionBloc>()
              .add(const RemoteSessionCtrlAltDel()),
        ),
      ],
    );
  }

  Widget _buildModifierKey({
    required String label,
    required bool isActive,
    required AppColorPalette colors,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 5),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            constraints: const BoxConstraints(minWidth: 42),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isActive ? colors.primary : colors.surfaceDark,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isActive ? colors.primary : colors.border,
                width: 1.2,
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: isActive ? colors.primaryButtonText : colors.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildKeyButton({
    required String label,
    required AppColorPalette colors,
    required VoidCallback onTap,
    IconData? icon,
    bool isPrimary = false,
    Color? textColor,
  }) {
    final effectiveColor =
        textColor ?? (isPrimary ? colors.primary : colors.textPrimary);
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
          child: Container(
            constraints: const BoxConstraints(minWidth: 38),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isPrimary
                  ? colors.primary.withValues(alpha: 0.12)
                  : colors.surfaceDark,
              borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
              border: Border.all(
                color: isPrimary ? colors.primary : colors.border,
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 12, color: effectiveColor),
                  const SizedBox(width: 4),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: effectiveColor,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMouseButton({
    required String label,
    required AppColorPalette colors,
    required VoidCallback onTap,
    bool isActive = false,
    bool isWarning = false,
    IconData? icon,
  }) {
    final activeBg = isWarning ? const Color(0xFFF59E0B) : colors.primary;
    return Padding(
      padding: const EdgeInsets.only(right: 5),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color:
                  isActive ? activeBg : colors.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isActive
                    ? activeBg
                    : colors.primary.withValues(alpha: 0.35),
                width: 1.1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: 14,
                    color: isActive ? Colors.white : colors.primary,
                  ),
                  const SizedBox(width: 4),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: isActive ? Colors.white : colors.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

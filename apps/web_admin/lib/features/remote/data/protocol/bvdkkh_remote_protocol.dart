import 'dart:convert';
import 'dart:typed_data';

void _writeUint64Be(ByteData bd, int offset, int value) {
  final hi = value ~/ 0x100000000;
  final lo = value & 0xFFFFFFFF;
  bd.setUint32(offset, hi, Endian.big);
  bd.setUint32(offset + 4, lo, Endian.big);
}

int _readUint64Be(ByteData bd, int offset) {
  final hi = bd.getUint32(offset, Endian.big);
  final lo = bd.getUint32(offset + 4, Endian.big);
  return hi * 0x100000000 + lo;
}

/// Clean-room BVDKKH binary frame header matching `bvdkkh-proto/src/frame.rs`:
/// `[magic: 2B "BK"][version: 1B = 1][channel: 1B][flags: 1B][reserved: 1B = 0][len: 4B BE]`
class BvdkkhProtocolConstants {
  static const int magic0 = 0x42; // 'B'
  static const int magic1 = 0x4B; // 'K'
  static const int version = 1;
  static const int headerLen = 10;
  static const int maxPayloadLen = 16 * 1024 * 1024;
  static const int videoHeaderLen = 16;
  static const int audioHeaderLen = 14;
  static const int pingPayloadLen = 9;
  static const int fileChunkHeaderLen = 13;
  static const int maxFileChunkBytes = 65536;

  static const int flagNone = 0x00;
  static const int flagEncrypted = 0x01;
  static const int flagCompressed = 0x02;
  static const int flagKeyframe = 0x04;
}

/// Channel IDs matching `bvdkkh-proto/src/frame.rs::Channel`.
enum BvdkkhChannel {
  control(1),
  video(2),
  audio(3),
  input(4),
  clipboard(5),
  fileTransfer(6),
  chat(7),
  whiteboard(8),
  ping(9),
  signaling(10);

  final int code;
  const BvdkkhChannel(this.code);

  bool get isEncryptable => this != BvdkkhChannel.signaling;

  static BvdkkhChannel fromCode(int code) {
    return BvdkkhChannel.values.firstWhere(
      (c) => c.code == code,
      orElse: () => throw FormatException('Unknown channel code: $code'),
    );
  }
}

class BvdkkhFrame {
  final BvdkkhChannel channel;
  final int flags;
  final Uint8List payload;

  const BvdkkhFrame({
    required this.channel,
    this.flags = 0,
    required this.payload,
  });

  factory BvdkkhFrame.json(BvdkkhChannel channel, Map<String, dynamic> body,
      {int flags = 0}) {
    return BvdkkhFrame(
      channel: channel,
      flags: flags,
      payload: Uint8List.fromList(utf8.encode(jsonEncode(body))),
    );
  }

  Map<String, dynamic> parseJson() =>
      jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;

  Uint8List encode() {
    if (payload.length > BvdkkhProtocolConstants.maxPayloadLen) {
      throw const FormatException('Frame payload exceeds 16 MiB');
    }
    final out = Uint8List(BvdkkhProtocolConstants.headerLen + payload.length);
    final bd = ByteData.sublistView(out);
    out[0] = BvdkkhProtocolConstants.magic0;
    out[1] = BvdkkhProtocolConstants.magic1;
    out[2] = BvdkkhProtocolConstants.version;
    out[3] = channel.code;
    out[4] = flags & 0xFF;
    out[5] = 0;
    bd.setUint32(6, payload.length, Endian.big);
    out.setRange(BvdkkhProtocolConstants.headerLen, out.length, payload);
    return out;
  }

  static BvdkkhFrame? tryDecode(Uint8List buffer,
      [void Function(int consumed)? onConsume]) {
    if (buffer.length < BvdkkhProtocolConstants.headerLen) return null;
    if (buffer[0] != BvdkkhProtocolConstants.magic0 ||
        buffer[1] != BvdkkhProtocolConstants.magic1) {
      throw const FormatException('Invalid BVDKKH frame magic');
    }
    final ver = buffer[2];
    if (ver != BvdkkhProtocolConstants.version) {
      throw FormatException('Unsupported protocol version: $ver');
    }
    final channel = BvdkkhChannel.fromCode(buffer[3]);
    final flags = buffer[4];
    final bd = ByteData.sublistView(buffer);
    final len = bd.getUint32(6, Endian.big);
    if (len > BvdkkhProtocolConstants.maxPayloadLen) {
      throw FormatException('Oversized frame payload: $len');
    }
    final total = BvdkkhProtocolConstants.headerLen + len;
    if (buffer.length < total) return null;
    final payload = Uint8List.fromList(
      buffer.sublist(BvdkkhProtocolConstants.headerLen, total),
    );
    onConsume?.call(total);
    return BvdkkhFrame(channel: channel, flags: flags, payload: payload);
  }
}

enum BvdkkhVideoCodec {
  h264(1),
  vp8(2),
  vp9(3),
  av1(4),
  h265(5);

  final int code;
  const BvdkkhVideoCodec(this.code);

  String get wireName => name;

  static BvdkkhVideoCodec fromCode(int code) {
    return BvdkkhVideoCodec.values.firstWhere(
      (c) => c.code == code,
      orElse: () => BvdkkhVideoCodec.h264,
    );
  }
}

class BvdkkhVideoFrame {
  final BvdkkhVideoCodec codec;
  final int displayIndex;
  final bool isKey;
  final int width;
  final int height;
  final int timestampUs;
  final Uint8List data;

  const BvdkkhVideoFrame({
    required this.codec,
    this.displayIndex = 0,
    required this.isKey,
    required this.width,
    required this.height,
    this.timestampUs = 0,
    required this.data,
  });

  Uint8List encodePayload() {
    final out = Uint8List(BvdkkhProtocolConstants.videoHeaderLen + data.length);
    final bd = ByteData.sublistView(out);
    out[0] = codec.code;
    out[1] = displayIndex;
    out[2] = isKey ? 1 : 0;
    out[3] = 0;
    bd.setUint16(4, width, Endian.big);
    bd.setUint16(6, height, Endian.big);
    _writeUint64Be(bd, 8, timestampUs);
    out.setRange(BvdkkhProtocolConstants.videoHeaderLen, out.length, data);
    return out;
  }

  static BvdkkhVideoFrame decodePayload(Uint8List raw) {
    if (raw.length < BvdkkhProtocolConstants.videoHeaderLen) {
      throw const FormatException('Video payload shorter than 16 bytes');
    }
    final bd = ByteData.sublistView(raw);
    return BvdkkhVideoFrame(
      codec: BvdkkhVideoCodec.fromCode(raw[0]),
      displayIndex: raw[1],
      isKey: raw[2] != 0,
      width: bd.getUint16(4, Endian.big),
      height: bd.getUint16(6, Endian.big),
      timestampUs: _readUint64Be(bd, 8),
      data: Uint8List.fromList(
          raw.sublist(BvdkkhProtocolConstants.videoHeaderLen)),
    );
  }
}

/// Audio codec IDs matching `bvdkkh-proto/src/media.rs::AudioCodec`.
enum BvdkkhAudioCodec {
  opus(1),
  pcm16(2);

  final int code;
  const BvdkkhAudioCodec(this.code);

  static BvdkkhAudioCodec fromCode(int code) {
    return BvdkkhAudioCodec.values.firstWhere(
      (c) => c.code == code,
      orElse: () => throw FormatException('Invalid audio codec id: $code'),
    );
  }
}

/// Audio packet matching `bvdkkh-proto/src/media.rs`:
/// `[codec: u8][channels: u8][sample_rate: u32 BE][timestamp_us: u64 BE][data...]`
class BvdkkhAudioFrame {
  final BvdkkhAudioCodec codec;
  final int channels;
  final int sampleRate;
  final int timestampUs;
  final Uint8List data;

  const BvdkkhAudioFrame({
    this.codec = BvdkkhAudioCodec.pcm16,
    this.channels = 2,
    this.sampleRate = 48000,
    this.timestampUs = 0,
    required this.data,
  });

  Uint8List encodePayload() {
    final out = Uint8List(BvdkkhProtocolConstants.audioHeaderLen + data.length);
    final bd = ByteData.sublistView(out);
    out[0] = codec.code;
    out[1] = channels;
    bd.setUint32(2, sampleRate, Endian.big);
    _writeUint64Be(bd, 6, timestampUs);
    out.setRange(BvdkkhProtocolConstants.audioHeaderLen, out.length, data);
    return out;
  }

  static BvdkkhAudioFrame decodePayload(Uint8List raw) {
    if (raw.length < BvdkkhProtocolConstants.audioHeaderLen) {
      throw const FormatException('Audio payload shorter than 14 bytes');
    }
    final bd = ByteData.sublistView(raw);
    return BvdkkhAudioFrame(
      codec: BvdkkhAudioCodec.fromCode(raw[0]),
      channels: raw[1],
      sampleRate: bd.getUint32(2, Endian.big),
      timestampUs: _readUint64Be(bd, 6),
      data: Uint8List.fromList(
          raw.sublist(BvdkkhProtocolConstants.audioHeaderLen)),
    );
  }
}

/// Ping/pong payload matching `bvdkkh-proto/src/media.rs::PingPayload` (9 bytes).
class BvdkkhPingPayload {
  final int timestampMs;
  final bool isPong;

  const BvdkkhPingPayload({
    required this.timestampMs,
    this.isPong = false,
  });

  Uint8List encode() {
    final out = Uint8List(BvdkkhProtocolConstants.pingPayloadLen);
    final bd = ByteData.sublistView(out);
    _writeUint64Be(bd, 0, timestampMs);
    out[8] = isPong ? 1 : 0;
    return out;
  }

  static BvdkkhPingPayload decode(Uint8List raw) {
    if (raw.length < BvdkkhProtocolConstants.pingPayloadLen) {
      throw const FormatException('Ping payload shorter than 9 bytes');
    }
    final bd = ByteData.sublistView(raw);
    return BvdkkhPingPayload(
      timestampMs: _readUint64Be(bd, 0),
      isPong: raw[8] != 0,
    );
  }
}

/// Binary file chunk matching `bvdkkh-proto/src/file_transfer.rs`:
/// `[transfer_id: u32 BE][offset: u64 BE][is_last: u8][data...]`
class BvdkkhFileChunk {
  final int transferId;
  final int offset;
  final bool isLast;
  final Uint8List data;

  const BvdkkhFileChunk({
    required this.transferId,
    required this.offset,
    required this.isLast,
    required this.data,
  });

  Uint8List encodePayload() {
    if (data.length > BvdkkhProtocolConstants.maxFileChunkBytes) {
      throw FormatException(
          'File chunk exceeds ${BvdkkhProtocolConstants.maxFileChunkBytes} bytes');
    }
    final out =
        Uint8List(BvdkkhProtocolConstants.fileChunkHeaderLen + data.length);
    final bd = ByteData.sublistView(out);
    bd.setUint32(0, transferId, Endian.big);
    _writeUint64Be(bd, 4, offset);
    out[12] = isLast ? 1 : 0;
    out.setRange(BvdkkhProtocolConstants.fileChunkHeaderLen, out.length, data);
    return out;
  }

  static BvdkkhFileChunk decodePayload(Uint8List raw) {
    if (raw.length < BvdkkhProtocolConstants.fileChunkHeaderLen) {
      throw const FormatException('File chunk shorter than 13 bytes');
    }
    final bd = ByteData.sublistView(raw);
    return BvdkkhFileChunk(
      transferId: bd.getUint32(0, Endian.big),
      offset: _readUint64Be(bd, 4),
      isLast: raw[12] != 0,
      data: Uint8List.fromList(
          raw.sublist(BvdkkhProtocolConstants.fileChunkHeaderLen)),
    );
  }
}

enum BvdkkhControlKey {
  alt,
  backspace,
  capsLock,
  control,
  delete,
  downArrow,
  end,
  escape,
  f1,
  f2,
  f3,
  f4,
  f5,
  f6,
  f7,
  f8,
  f9,
  f10,
  f11,
  f12,
  home,
  leftArrow,
  meta,
  option,
  pageDown,
  pageUp,
  enter,
  rightArrow,
  shift,
  space,
  tab,
  upArrow,
  numpad0,
  numpad1,
  numpad2,
  numpad3,
  numpad4,
  numpad5,
  numpad6,
  numpad7,
  numpad8,
  numpad9,
  numpadEnter,
  numpadAdd,
  numpadSubtract,
  numpadMultiply,
  numpadDivide,
  numpadDecimal,
  numLock,
  scrollLock,
  printScreen,
  pause,
  insert,
  lControl,
  rControl,
  lShift,
  rShift,
  lAlt,
  rAlt,
  lMeta,
  rMeta,
  appsMenu,
  ctrlAltDel,
  lockScreen,
}

/// Maps [BvdkkhControlKey] to Rust `RemoteControlKey` `snake_case` wire names.
extension BvdkkhControlKeyWire on BvdkkhControlKey {
  String get wireName {
    switch (this) {
      case BvdkkhControlKey.alt:
        return 'alt';
      case BvdkkhControlKey.backspace:
        return 'backspace';
      case BvdkkhControlKey.capsLock:
        return 'caps_lock';
      case BvdkkhControlKey.control:
        return 'control';
      case BvdkkhControlKey.delete:
        return 'delete';
      case BvdkkhControlKey.downArrow:
        return 'down_arrow';
      case BvdkkhControlKey.end:
        return 'end';
      case BvdkkhControlKey.escape:
        return 'escape';
      case BvdkkhControlKey.f1:
        return 'f1';
      case BvdkkhControlKey.f2:
        return 'f2';
      case BvdkkhControlKey.f3:
        return 'f3';
      case BvdkkhControlKey.f4:
        return 'f4';
      case BvdkkhControlKey.f5:
        return 'f5';
      case BvdkkhControlKey.f6:
        return 'f6';
      case BvdkkhControlKey.f7:
        return 'f7';
      case BvdkkhControlKey.f8:
        return 'f8';
      case BvdkkhControlKey.f9:
        return 'f9';
      case BvdkkhControlKey.f10:
        return 'f10';
      case BvdkkhControlKey.f11:
        return 'f11';
      case BvdkkhControlKey.f12:
        return 'f12';
      case BvdkkhControlKey.home:
        return 'home';
      case BvdkkhControlKey.leftArrow:
        return 'left_arrow';
      case BvdkkhControlKey.meta:
        return 'meta';
      case BvdkkhControlKey.option:
        return 'option';
      case BvdkkhControlKey.pageDown:
        return 'page_down';
      case BvdkkhControlKey.pageUp:
        return 'page_up';
      case BvdkkhControlKey.enter:
        return 'return';
      case BvdkkhControlKey.rightArrow:
        return 'right_arrow';
      case BvdkkhControlKey.shift:
        return 'shift';
      case BvdkkhControlKey.space:
        return 'space';
      case BvdkkhControlKey.tab:
        return 'tab';
      case BvdkkhControlKey.upArrow:
        return 'up_arrow';
      case BvdkkhControlKey.numpad0:
        return 'numpad0';
      case BvdkkhControlKey.numpad1:
        return 'numpad1';
      case BvdkkhControlKey.numpad2:
        return 'numpad2';
      case BvdkkhControlKey.numpad3:
        return 'numpad3';
      case BvdkkhControlKey.numpad4:
        return 'numpad4';
      case BvdkkhControlKey.numpad5:
        return 'numpad5';
      case BvdkkhControlKey.numpad6:
        return 'numpad6';
      case BvdkkhControlKey.numpad7:
        return 'numpad7';
      case BvdkkhControlKey.numpad8:
        return 'numpad8';
      case BvdkkhControlKey.numpad9:
        return 'numpad9';
      case BvdkkhControlKey.numpadEnter:
        return 'numpad_enter';
      case BvdkkhControlKey.numpadAdd:
        return 'numpad_add';
      case BvdkkhControlKey.numpadSubtract:
        return 'numpad_subtract';
      case BvdkkhControlKey.numpadMultiply:
        return 'numpad_multiply';
      case BvdkkhControlKey.numpadDivide:
        return 'numpad_divide';
      case BvdkkhControlKey.numpadDecimal:
        return 'numpad_decimal';
      case BvdkkhControlKey.numLock:
        return 'num_lock';
      case BvdkkhControlKey.scrollLock:
        return 'scroll_lock';
      case BvdkkhControlKey.printScreen:
        return 'print_screen';
      case BvdkkhControlKey.pause:
        return 'pause';
      case BvdkkhControlKey.insert:
        return 'insert';
      case BvdkkhControlKey.lControl:
        return 'l_control';
      case BvdkkhControlKey.rControl:
        return 'r_control';
      case BvdkkhControlKey.lShift:
        return 'l_shift';
      case BvdkkhControlKey.rShift:
        return 'r_shift';
      case BvdkkhControlKey.lAlt:
        return 'l_alt';
      case BvdkkhControlKey.rAlt:
        return 'r_alt';
      case BvdkkhControlKey.lMeta:
        return 'l_meta';
      case BvdkkhControlKey.rMeta:
        return 'r_meta';
      case BvdkkhControlKey.appsMenu:
        return 'apps_menu';
      case BvdkkhControlKey.ctrlAltDel:
        return 'ctrl_alt_del';
      case BvdkkhControlKey.lockScreen:
        return 'lock_screen';
    }
  }
}

class BvdkkhKeyEvent {
  final bool down;
  final bool press;
  BvdkkhControlKey? controlKey;
  int? chr;
  final String? unicode;
  final List<BvdkkhControlKey> modifiers;

  BvdkkhKeyEvent({
    this.down = false,
    this.press = false,
    this.controlKey,
    this.chr,
    this.unicode,
    this.modifiers = const [],
  });

  Map<String, dynamic> toJson() => {
        'kind': 'key',
        'down': down,
        'press': press,
        if (controlKey != null) 'control_key': controlKey!.wireName,
        if (chr != null) 'chr': chr,
        if (unicode != null) 'unicode': unicode,
        'modifiers': modifiers.map((m) => m.wireName).toList(),
      };
}

class BvdkkhMouseEvent {
  final int mask;
  final int x;
  final int y;
  final List<BvdkkhControlKey> modifiers;

  const BvdkkhMouseEvent({
    required this.mask,
    required this.x,
    required this.y,
    this.modifiers = const [],
  });

  Map<String, dynamic> toJson() => {
        'kind': 'mouse',
        'mask': mask,
        'x': x,
        'y': y,
        'modifiers': modifiers.map((m) => m.wireName).toList(),
      };
}

class BvdkkhClipboardMsg {
  final Uint8List content;
  final bool compress;
  final int format;

  const BvdkkhClipboardMsg({
    required this.content,
    this.compress = false,
    this.format = 0,
  });

  Map<String, dynamic> toJson() => {
        'content_b64': base64Encode(content),
        'compress': compress,
        'format': format,
      };

  /// Encodes as Rust `ControlMsg::ClipboardSync`.
  Map<String, dynamic> toSyncJson() => {
        'type': 'clipboard_sync',
        'text': compress ? base64Encode(content) : utf8.decode(content),
        'compressed': compress,
      };

  factory BvdkkhClipboardMsg.fromJson(Map<String, dynamic> json) {
    if (json.containsKey('text') && !json.containsKey('content_b64')) {
      final text = json['text'] as String? ?? '';
      final compressed = json['compressed'] as bool? ?? false;
      return BvdkkhClipboardMsg(
        content: compressed
            ? base64Decode(text)
            : Uint8List.fromList(utf8.encode(text)),
        compress: compressed,
      );
    }
    return BvdkkhClipboardMsg(
      content: base64Decode(json['content_b64'] as String? ?? ''),
      compress: json['compress'] as bool? ?? false,
      format: (json['format'] as num?)?.toInt() ?? 0,
    );
  }
}

enum BvdkkhFileEntryType {
  dir(1),
  file(2),
  symlink(3);

  final int code;
  const BvdkkhFileEntryType(this.code);

  static BvdkkhFileEntryType fromNameOrCode(dynamic v) {
    if (v is int) {
      return BvdkkhFileEntryType.values
          .firstWhere((e) => e.code == v, orElse: () => BvdkkhFileEntryType.file);
    }
    final s = v?.toString().toLowerCase() ?? 'file';
    if (s == 'dir' || s == 'dir_drive' || s == 'directory') {
      return BvdkkhFileEntryType.dir;
    }
    if (s == 'dir_link' || s == 'symlink') return BvdkkhFileEntryType.symlink;
    return BvdkkhFileEntryType.file;
  }
}

class BvdkkhFileEntry {
  final String name;
  final BvdkkhFileEntryType entryType;
  final int size;
  final int modifiedDate;

  const BvdkkhFileEntry({
    required this.name,
    required this.entryType,
    this.size = 0,
    this.modifiedDate = 0,
  });

  bool get isDir => entryType == BvdkkhFileEntryType.dir;
  int get modifiedTime => modifiedDate;

  factory BvdkkhFileEntry.fromJson(Map<String, dynamic> json) =>
      BvdkkhFileEntry(
        name: json['name'] as String? ?? '',
        entryType: BvdkkhFileEntryType.fromNameOrCode(json['entry_type']),
        size: (json['size'] as num?)?.toInt() ?? 0,
        modifiedDate:
            ((json['modified_time'] ?? json['modified_date']) as num?)
                    ?.toInt() ??
                0,
      );
}

class BvdkkhFileDirectory {
  final int id;
  final String path;
  final List<BvdkkhFileEntry> entries;

  const BvdkkhFileDirectory({
    required this.id,
    required this.path,
    required this.entries,
  });

  factory BvdkkhFileDirectory.fromJson(Map<String, dynamic> json) =>
      BvdkkhFileDirectory(
        id: ((json['request_id'] ?? json['id']) as num?)?.toInt() ?? 0,
        path: json['path'] as String? ?? '',
        entries: (json['entries'] as List<dynamic>? ?? [])
            .map((e) => BvdkkhFileEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class BvdkkhFileBlock {
  final int id;
  final int fileNum;
  final Uint8List data;
  final bool compressed;

  const BvdkkhFileBlock({
    required this.id,
    this.fileNum = 0,
    required this.data,
    this.compressed = false,
  });
}

class BvdkkhFileDone {
  final int id;
  final int fileNum;

  const BvdkkhFileDone({required this.id, this.fileNum = 0});
}

class BvdkkhFileError {
  final int id;
  final String error;
  final int fileNum;

  const BvdkkhFileError({
    required this.id,
    required this.error,
    this.fileNum = 0,
  });
}

class BvdkkhFileResponse {
  final BvdkkhFileDirectory? dir;
  final BvdkkhFileBlock? block;
  final BvdkkhFileDone? done;
  final BvdkkhFileError? error;
  final int? actionOkRequestId;

  const BvdkkhFileResponse({
    this.dir,
    this.block,
    this.done,
    this.error,
    this.actionOkRequestId,
  });

  bool get hasDir => dir != null;
  bool get hasBlock => block != null;
  bool get hasDone => done != null;
  bool get hasError => error != null;
  bool get hasActionOk => actionOkRequestId != null;
}

class BvdkkhWhiteboardStroke {
  final String colorHex;
  final double strokeWidth;
  final List<List<double>> normalizedPoints;

  const BvdkkhWhiteboardStroke({
    required this.colorHex,
    required this.strokeWidth,
    required this.normalizedPoints,
  });

  Map<String, dynamic> toJson() => {
        'color': colorHex,
        'width': strokeWidth,
        'points': normalizedPoints,
      };

  /// Encodes as Rust `ControlMsg::WhiteboardStroke`.
  Map<String, dynamic> toControlJson({
    String? strokeId,
    bool clearAll = false,
  }) =>
      {
        'type': 'whiteboard_stroke',
        'stroke_id':
            strokeId ?? 'stroke-${DateTime.now().microsecondsSinceEpoch}',
        'color_argb': _parseHexColorArgb(colorHex),
        'width': strokeWidth,
        'points': normalizedPoints,
        'clear_all': clearAll,
      };

  static int _parseHexColorArgb(String hex) {
    final clean = hex.replaceFirst('#', '').trim();
    if (clean.length == 6) {
      return int.tryParse('FF$clean', radix: 16) ?? 0xFF0D9488;
    }
    if (clean.length == 8) {
      return int.tryParse(clean, radix: 16) ?? 0xFF0D9488;
    }
    return 0xFF0D9488;
  }

  static String _formatHexColorArgb(int argb) {
    final rgb = (argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();
    return '#$rgb';
  }

  factory BvdkkhWhiteboardStroke.fromJson(Map<String, dynamic> json) {
    final rawArgb = json['color_argb'];
    final colorHex = json['color'] as String? ??
        (rawArgb is num ? _formatHexColorArgb(rawArgb.toInt()) : '#0D9488');
    return BvdkkhWhiteboardStroke(
      colorHex: colorHex,
      strokeWidth: (json['width'] as num?)?.toDouble() ?? 3.0,
      normalizedPoints: (json['points'] as List<dynamic>? ?? [])
          .map((p) => (p as List<dynamic>)
              .map((v) => (v as num).toDouble())
              .toList())
          .toList(),
    );
  }
}

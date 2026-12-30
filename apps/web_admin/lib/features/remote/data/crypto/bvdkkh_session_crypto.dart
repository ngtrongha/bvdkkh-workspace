import 'dart:convert';
import 'package:crypto/crypto.dart' as crypto;
import 'package:pinenacl/tweetnacl.dart';
import 'package:pinenacl/x25519.dart';
import 'package:pointycastle/api.dart' show AEADParameters, KeyParameter;
import 'package:pointycastle/macs/poly1305.dart';
import 'package:pointycastle/stream/chacha20poly1305.dart';
import 'package:pointycastle/stream/chacha7539.dart';

/// Clean-room hospital session cryptography helpers matching `bvdkkh-crypto`.
class BvdkkhSessionCrypto {
  static const String _initToRespDomain = 'bvdkkh-e2ee-v1-init-to-resp';
  static const String _respToInitDomain = 'bvdkkh-e2ee-v1-resp-to-init';

  static Uint8List sha256Bytes(List<int> input) {
    return Uint8List.fromList(crypto.sha256.convert(input).bytes);
  }

  static Uint8List _deriveDirectionalKey(
      Uint8List sharedSecret, String domain) {
    final domainBytes = utf8.encode(domain);
    final buf = Uint8List(domainBytes.length + sharedSecret.length);
    buf.setRange(0, domainBytes.length, domainBytes);
    buf.setRange(domainBytes.length, buf.length, sharedSecret);
    return sha256Bytes(buf);
  }
}

/// Ephemeral X25519 key pair matching `bvdkkh_crypto::session::EphemeralKeyPair`.
class BvdkkhEphemeralKeyPair {
  final Uint8List privateKey;
  final Uint8List publicKey;

  const BvdkkhEphemeralKeyPair._(this.privateKey, this.publicKey);

  factory BvdkkhEphemeralKeyPair.generate() {
    final priv = PrivateKey.generate();
    final privBytes = Uint8List.fromList(priv);
    final pubBytes = Uint8List.fromList(priv.publicKey);
    return BvdkkhEphemeralKeyPair._(privBytes, pubBytes);
  }

  factory BvdkkhEphemeralKeyPair.fromPrivateBytes(Uint8List privateBytes) {
    if (privateBytes.length != 32) {
      throw ArgumentError('X25519 private key must be 32 bytes');
    }
    final privCopy = Uint8List.fromList(privateBytes);
    final pub = Uint8List(32);
    TweetNaCl.crypto_scalarmult_base(pub, privCopy);
    return BvdkkhEphemeralKeyPair._(privCopy, pub);
  }

  Uint8List diffieHellman(Uint8List peerPublicBytes) {
    if (peerPublicBytes.length != 32) {
      throw ArgumentError('X25519 peer public key must be 32 bytes');
    }
    final shared = Uint8List(32);
    TweetNaCl.crypto_scalarmult(shared, privateKey, peerPublicBytes);
    return shared;
  }

  BvdkkhSessionCipher deriveSessionCipher(
    Uint8List peerPublicBytes, {
    required bool isInitiator,
  }) {
    final shared = diffieHellman(peerPublicBytes);
    final initToResp = BvdkkhSessionCrypto._deriveDirectionalKey(
      shared,
      BvdkkhSessionCrypto._initToRespDomain,
    );
    final respToInit = BvdkkhSessionCrypto._deriveDirectionalKey(
      shared,
      BvdkkhSessionCrypto._respToInitDomain,
    );
    if (isInitiator) {
      return BvdkkhSessionCipher(sendKey: initToResp, recvKey: respToInit);
    }
    return BvdkkhSessionCipher(sendKey: respToInit, recvKey: initToResp);
  }
}

/// Full-duplex ChaCha20-Poly1305 session cipher matching `bvdkkh_crypto::session::SessionCipher`.
///
/// Packet format: `[seq_u64_be: 8B][ciphertext + 16B Poly1305 tag]`
/// Nonce format: `[0, 0, 0, 0, seq_u64_be]` (12B)
class BvdkkhSessionCipher {
  static const int seqLen = 8;
  static const int tagLen = 16;
  static const int nonceLen = 12;

  final Uint8List _sendKey;
  final Uint8List _recvKey;
  int _sendSeq = 0;
  int _expectedRecvSeq = 0;

  BvdkkhSessionCipher({
    required Uint8List sendKey,
    required Uint8List recvKey,
  })  : _sendKey = Uint8List.fromList(sendKey),
        _recvKey = Uint8List.fromList(recvKey) {
    if (_sendKey.length != 32 || _recvKey.length != 32) {
      throw ArgumentError('Session keys must be 32 bytes');
    }
  }

  int get sendSeq => _sendSeq;
  int get expectedRecvSeq => _expectedRecvSeq;

  static Uint8List _seqToNonce(int seq) {
    final nonce = Uint8List(nonceLen);
    final bd = ByteData.sublistView(nonce);
    bd.setUint32(4, seq ~/ 0x100000000, Endian.big);
    bd.setUint32(8, seq & 0xFFFFFFFF, Endian.big);
    return nonce;
  }

  Uint8List encrypt(Uint8List plaintext, Uint8List aad) {
    final seq = _sendSeq;
    final nonce = _seqToNonce(seq);
    final cipher = ChaCha20Poly1305(ChaCha7539Engine(), Poly1305())
      ..init(
        true,
        AEADParameters(KeyParameter(_sendKey), tagLen * 8, nonce, aad),
      );

    final sealed = Uint8List(cipher.getOutputSize(plaintext.length));
    final offset =
        cipher.processBytes(plaintext, 0, plaintext.length, sealed, 0);
    final finalLen = cipher.doFinal(sealed, offset);
    final totalSealed = offset + finalLen;

    final out = Uint8List(seqLen + totalSealed);
    final bd = ByteData.sublistView(out);
    bd.setUint32(0, seq ~/ 0x100000000, Endian.big);
    bd.setUint32(4, seq & 0xFFFFFFFF, Endian.big);
    out.setRange(seqLen, out.length, sealed, 0);

    _sendSeq = seq + 1;
    return out;
  }

  Uint8List decrypt(Uint8List packet, Uint8List aad) {
    if (packet.length < seqLen + tagLen) {
      throw const FormatException('Truncated encrypted packet');
    }
    final bd = ByteData.sublistView(packet);
    final seqHi = bd.getUint32(0, Endian.big);
    final seqLo = bd.getUint32(4, Endian.big);
    final seq = seqHi * 0x100000000 + seqLo;
    if (seq < _expectedRecvSeq) {
      throw StateError('Replay detected for seq $seq (< $_expectedRecvSeq)');
    }

    final nonce = _seqToNonce(seq);
    final cipher = ChaCha20Poly1305(ChaCha7539Engine(), Poly1305())
      ..init(
        false,
        AEADParameters(KeyParameter(_recvKey), tagLen * 8, nonce, aad),
      );

    final body = Uint8List.sublistView(packet, seqLen);
    final out = Uint8List(cipher.getOutputSize(body.length));
    final offset = cipher.processBytes(body, 0, body.length, out, 0);
    final finalLen = cipher.doFinal(out, offset);

    _expectedRecvSeq = seq + 1;
    return Uint8List.fromList(Uint8List.sublistView(out, 0, offset + finalLen));
  }
}

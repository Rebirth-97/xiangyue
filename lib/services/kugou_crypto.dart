import 'dart:convert';
import 'dart:typed_data';
import 'platform_playlist_importer_io.dart';

/// 酷狗客户端认证协议纯 Dart 加密实现（零第三方依赖）：
/// - AES-256-CBC + PKCS7（用于 v7/login_by_verifycode 的 params 加密与 secu_params 解密）
/// - RSA-1024 Raw（右零填充至 128 字节，用于 pk 加密）
/// - signParamsKey（用于客户端请求 key 校验）
class KugouCrypto {
  KugouCrypto._();

  static const String _rsaModulusHex =
      'c8006ed03842d2628209bd314984ca5ed6cfe06e30c95f9d4704d9c49791d7a9'
      '35ba950ecb0bc8ebf5f5994f0bac927a7eb151b3c1de343303fa539c83136ecc'
      'fd7d7e511e2dbce18eaa9f784c9b50d443e75865979e0a5e216e46c684066a8d'
      '6b998580bbaa22d73f5790286bb14742e83244e44db6d707ffe162c5c7002d45';

  static const String _liteRsaModulusHex =
      'c40a2d0da76511f3bb1cc2bbd3afbd8bea83b4d6b05b6c13eb8920c53f1af767'
      '9b32ba0d0edb843240ef1b836efed3ee240734c14c1399fd6594d16af22f5252'
      '5d14d72e0155c6dcc8638d4f7bb94f3a0b1f4c29f991972f2a160a25eb0a9e72'
      '4336be7f69bbd319ffab1c6dd8470b021dc434f3faba89f4a2a01b33bdbdd08b';

  static final BigInt _rsaN = BigInt.parse(_rsaModulusHex, radix: 16);
  static final BigInt _liteRsaN = BigInt.parse(_liteRsaModulusHex, radix: 16);
  static final BigInt _rsaE = BigInt.from(65537);

  static String signParamsKey(
    int dateTimeMs, {
    bool isLite = false,
    String? appId,
    String? clientVer,
  }) {
    final salt = isLite ? 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA' : 'OIlwieks28dk2k092lksi2UIkp';
    final aid = appId ?? (isLite ? '3116' : '1005');
    final ver = clientVer ?? (isLite ? '11440' : '20489');
    return PlatformPlaylistImporter.computeMd5Hex('$aid$salt$ver$dateTimeMs');
  }

  /// 概念版 (lite 3116) 手机号登录所需 t1 参数加密
  static String encryptLiteT1(int dateTimeMs) {
    return aes256CbcEncryptHex(
      '|$dateTimeMs',
      '5e4ef500e9597fe004bd09a46d8add98',
      '04bd09a46d8add98',
    );
  }

  /// 概念版 (lite 3116) 手机号登录所需 t2 参数加密
  static String encryptLiteT2(
    int dateTimeMs, {
    String guid = '70a02aad1ce4648e7dca77f2afa7b182',
    String mac = '02:00:00:00:00:00',
    String dev = 'XIANGYUE01',
  }) {
    return aes256CbcEncryptHex(
      '$guid|0f607264fc6318a92b9e13c65db7cd3c|$mac|$dev|$dateTimeMs',
      'fd14b35e3f81af3817a20ae7adae7020',
      '17a20ae7adae7020',
    );
  }

  /// RSA-1024 Raw 加密（支持标准版 1005 / 概念版 3116 公钥，右零填充至 128 字节，返回 256 位大写 Hex）
  static String rsaRawEncryptUpperHex(String plaintext, {bool isLite = false}) {
    final src = utf8.encode(plaintext);
    if (src.length > 128) {
      throw ArgumentError('RSA-1024 plaintext exceeds 128 bytes');
    }
    final padded = Uint8List(128);
    padded.setRange(0, src.length, src);
    final mHex = _bytesToHex(padded);
    final m = BigInt.parse(mHex, radix: 16);
    final c = m.modPow(_rsaE, isLite ? _liteRsaN : _rsaN);
    return c.toRadixString(16).padLeft(256, '0').toUpperCase();
  }

  /// AES-256-CBC + PKCS7 加密（key 为 32 字节 UTF-8，iv 为 16 字节 UTF-8，返回小写 Hex）
  static String aes256CbcEncryptHex(String plaintext, String keyUtf8, String ivUtf8) {
    final key = Uint8List.fromList(utf8.encode(keyUtf8));
    final iv = Uint8List.fromList(utf8.encode(ivUtf8));
    if (key.length != 32 || iv.length != 16) {
      throw ArgumentError('AES-256-CBC requires 32-byte key and 16-byte iv');
    }
    final raw = utf8.encode(plaintext);
    final padLen = 16 - (raw.length % 16);
    final padded = Uint8List(raw.length + padLen);
    padded.setRange(0, raw.length, raw);
    for (int i = raw.length; i < padded.length; i++) {
      padded[i] = padLen;
    }

    final rk = _expandKey256(key);
    final out = Uint8List(padded.length);
    final prev = Uint8List.fromList(iv);
    final block = Uint8List(16);

    for (int off = 0; off < padded.length; off += 16) {
      for (int i = 0; i < 16; i++) {
        block[i] = padded[off + i] ^ prev[i];
      }
      final enc = _encryptBlock256(block, rk);
      out.setRange(off, off + 16, enc);
      prev.setRange(0, 16, enc);
    }
    return _bytesToHex(out);
  }

  /// AES-256-CBC + PKCS7 解密（密文为 Hex 字符串，返回 UTF-8 明文）
  static String aes256CbcDecryptUtf8(String cipherHex, String keyUtf8, String ivUtf8) {
    final key = Uint8List.fromList(utf8.encode(keyUtf8));
    final iv = Uint8List.fromList(utf8.encode(ivUtf8));
    if (key.length != 32 || iv.length != 16) {
      throw ArgumentError('AES-256-CBC requires 32-byte key and 16-byte iv');
    }
    final cipher = _hexToBytes(cipherHex);
    if (cipher.isEmpty || cipher.length % 16 != 0) {
      throw FormatException('Invalid AES ciphertext length: ${cipher.length}');
    }

    final rk = _expandKey256(key);
    final out = Uint8List(cipher.length);
    final prev = Uint8List.fromList(iv);
    final block = Uint8List(16);

    for (int off = 0; off < cipher.length; off += 16) {
      block.setRange(0, 16, cipher, off);
      final dec = _decryptBlock256(block, rk);
      for (int i = 0; i < 16; i++) {
        out[off + i] = dec[i] ^ prev[i];
      }
      prev.setRange(0, 16, block);
    }

    final padLen = out.last;
    if (padLen < 1 || padLen > 16 || padLen > out.length) {
      return utf8.decode(out, allowMalformed: true);
    }
    return utf8.decode(out.sublist(0, out.length - padLen), allowMalformed: true);
  }

  static String _bytesToHex(Uint8List bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  static Uint8List _hexToBytes(String hex) {
    final clean = hex.trim();
    final len = clean.length ~/ 2;
    final out = Uint8List(len);
    for (int i = 0; i < len; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  // ---- FIPS-197 AES-256 Core ----
  static const List<int> _sbox = [
    0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
    0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
    0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
    0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
    0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
    0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
    0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
    0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
    0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
    0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
    0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
    0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
    0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
    0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
    0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
    0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16,
  ];

  static const List<int> _invSbox = [
    0x52, 0x09, 0x6a, 0xd5, 0x30, 0x36, 0xa5, 0x38, 0xbf, 0x40, 0xa3, 0x9e, 0x81, 0xf3, 0xd7, 0xfb,
    0x7c, 0xe3, 0x39, 0x82, 0x9b, 0x2f, 0xff, 0x87, 0x34, 0x8e, 0x43, 0x44, 0xc4, 0xde, 0xe9, 0xcb,
    0x54, 0x7b, 0x94, 0x32, 0xa6, 0xc2, 0x23, 0x3d, 0xee, 0x4c, 0x95, 0x0b, 0x42, 0xfa, 0xc3, 0x4e,
    0x08, 0x2e, 0xa1, 0x66, 0x28, 0xd9, 0x24, 0xb2, 0x76, 0x5b, 0xa2, 0x49, 0x6d, 0x8b, 0xd1, 0x25,
    0x72, 0xf8, 0xf6, 0x64, 0x86, 0x68, 0x98, 0x16, 0xd4, 0xa4, 0x5c, 0xcc, 0x5d, 0x65, 0xb6, 0x92,
    0x6c, 0x70, 0x48, 0x50, 0xfd, 0xed, 0xb9, 0xda, 0x5e, 0x15, 0x46, 0x57, 0xa7, 0x8d, 0x9d, 0x84,
    0x90, 0xd8, 0xab, 0x00, 0x8c, 0xbc, 0xd3, 0x0a, 0xf7, 0xe4, 0x58, 0x05, 0xb8, 0xb3, 0x45, 0x06,
    0xd0, 0x2c, 0x1e, 0x8f, 0xca, 0x3f, 0x0f, 0x02, 0xc1, 0xaf, 0xbd, 0x03, 0x01, 0x13, 0x8a, 0x6b,
    0x3a, 0x91, 0x11, 0x41, 0x4f, 0x67, 0xdc, 0xea, 0x97, 0xf2, 0xcf, 0xce, 0xf0, 0xb4, 0xe6, 0x73,
    0x96, 0xac, 0x74, 0x22, 0xe7, 0xad, 0x35, 0x85, 0xe2, 0xf9, 0x37, 0xe8, 0x1c, 0x75, 0xdf, 0x6e,
    0x47, 0xf1, 0x1a, 0x71, 0x1d, 0x29, 0xc5, 0x89, 0x6f, 0xb7, 0x62, 0x0e, 0xaa, 0x18, 0xbe, 0x1b,
    0xfc, 0x56, 0x3e, 0x4b, 0xc6, 0xd2, 0x79, 0x20, 0x9a, 0xdb, 0xc0, 0xfe, 0x78, 0xcd, 0x5a, 0xf4,
    0x1f, 0xdd, 0xa8, 0x33, 0x88, 0x07, 0xc7, 0x31, 0xb1, 0x12, 0x10, 0x59, 0x27, 0x80, 0xec, 0x5f,
    0x60, 0x51, 0x7f, 0xa9, 0x19, 0xb5, 0x4a, 0x0d, 0x2d, 0xe5, 0x7a, 0x9f, 0x93, 0xc9, 0x9c, 0xef,
    0xa0, 0xe0, 0x3b, 0x4d, 0xae, 0x2a, 0xf5, 0xb0, 0xc8, 0xeb, 0xbb, 0x3c, 0x83, 0x53, 0x99, 0x61,
    0x17, 0x2b, 0x04, 0x7e, 0xba, 0x77, 0xd6, 0x26, 0xe1, 0x69, 0x14, 0x63, 0x55, 0x21, 0x0c, 0x7d,
  ];

  static const List<int> _rcon = [0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40];

  static Uint8List _expandKey256(Uint8List key) {
    // 14 rounds -> 15 * 16 = 240 bytes
    final w = Uint8List(240);
    w.setRange(0, 32, key);
    int bytesGenerated = 32;
    int rconIter = 1;
    final temp = Uint8List(4);

    while (bytesGenerated < 240) {
      for (int i = 0; i < 4; i++) {
        temp[i] = w[bytesGenerated - 4 + i];
      }
      if (bytesGenerated % 32 == 0) {
        final t0 = temp[0];
        temp[0] = _sbox[temp[1]] ^ _rcon[rconIter++];
        temp[1] = _sbox[temp[2]];
        temp[2] = _sbox[temp[3]];
        temp[3] = _sbox[t0];
      } else if (bytesGenerated % 32 == 16) {
        for (int i = 0; i < 4; i++) {
          temp[i] = _sbox[temp[i]];
        }
      }
      for (int i = 0; i < 4; i++) {
        w[bytesGenerated] = w[bytesGenerated - 32] ^ temp[i];
        bytesGenerated++;
      }
    }
    return w;
  }

  static int _gmul(int a, int b) {
    int p = 0;
    for (int i = 0; i < 8; i++) {
      if ((b & 1) != 0) p ^= a;
      final hi = a & 0x80;
      a = (a << 1) & 0xff;
      if (hi != 0) a ^= 0x1b;
      b >>= 1;
    }
    return p;
  }

  static void _addRoundKey(Uint8List s, Uint8List rk, int round) {
    final off = round * 16;
    for (int i = 0; i < 16; i++) {
      s[i] ^= rk[off + i];
    }
  }

  static Uint8List _encryptBlock256(Uint8List input, Uint8List rk) {
    final s = Uint8List.fromList(input);
    _addRoundKey(s, rk, 0);
    for (int r = 1; r <= 14; r++) {
      // SubBytes
      for (int i = 0; i < 16; i++) {
        s[i] = _sbox[s[i]];
      }
      // ShiftRows (column-major)
      int t = s[1];
      s[1] = s[5];
      s[5] = s[9];
      s[9] = s[13];
      s[13] = t;

      t = s[2];
      s[2] = s[10];
      s[10] = t;
      t = s[6];
      s[6] = s[14];
      s[14] = t;

      t = s[15];
      s[15] = s[11];
      s[11] = s[7];
      s[7] = s[3];
      s[3] = t;

      // MixColumns
      if (r < 14) {
        for (int c = 0; c < 4; c++) {
          final i = c * 4;
          final a0 = s[i], a1 = s[i + 1], a2 = s[i + 2], a3 = s[i + 3];
          s[i] = _gmul(a0, 2) ^ _gmul(a1, 3) ^ a2 ^ a3;
          s[i + 1] = a0 ^ _gmul(a1, 2) ^ _gmul(a2, 3) ^ a3;
          s[i + 2] = a0 ^ a1 ^ _gmul(a2, 2) ^ _gmul(a3, 3);
          s[i + 3] = _gmul(a0, 3) ^ a1 ^ a2 ^ _gmul(a3, 2);
        }
      }
      _addRoundKey(s, rk, r);
    }
    return s;
  }

  static Uint8List _decryptBlock256(Uint8List input, Uint8List rk) {
    final s = Uint8List.fromList(input);
    _addRoundKey(s, rk, 14);
    for (int r = 13; r >= 0; r--) {
      // InvShiftRows
      int t = s[13];
      s[13] = s[9];
      s[9] = s[5];
      s[5] = s[1];
      s[1] = t;

      t = s[2];
      s[2] = s[10];
      s[10] = t;
      t = s[6];
      s[6] = s[14];
      s[14] = t;

      t = s[3];
      s[3] = s[7];
      s[7] = s[11];
      s[11] = s[15];
      s[15] = t;

      // InvSubBytes
      for (int i = 0; i < 16; i++) {
        s[i] = _invSbox[s[i]];
      }
      _addRoundKey(s, rk, r);

      // InvMixColumns
      if (r > 0) {
        for (int c = 0; c < 4; c++) {
          final i = c * 4;
          final a0 = s[i], a1 = s[i + 1], a2 = s[i + 2], a3 = s[i + 3];
          s[i] = _gmul(a0, 0x0e) ^ _gmul(a1, 0x0b) ^ _gmul(a2, 0x0d) ^ _gmul(a3, 0x09);
          s[i + 1] = _gmul(a0, 0x09) ^ _gmul(a1, 0x0e) ^ _gmul(a2, 0x0b) ^ _gmul(a3, 0x0d);
          s[i + 2] = _gmul(a0, 0x0d) ^ _gmul(a1, 0x09) ^ _gmul(a2, 0x0e) ^ _gmul(a3, 0x0b);
          s[i + 3] = _gmul(a0, 0x0b) ^ _gmul(a1, 0x0d) ^ _gmul(a2, 0x09) ^ _gmul(a3, 0x0e);
        }
      }
    }
    return s;
  }
}

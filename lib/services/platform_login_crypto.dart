import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// 纯 Dart 登录协议加解密工具：酷我客户端 DES（自定义位序 ECB）与网易云 weapi（AES-128-CBC + RSA）。
/// 无任何第三方依赖，可在 Flutter test 中直接离线验证。
class PlatformLoginCrypto {
  PlatformLoginCrypto._();

  static const List<int> _kwC = <int>[
      0x1, 0x2, 0x4, 0x8, 0x10, 0x20, 0x40, 0x80,
      0x100, 0x200, 0x400, 0x800, 0x1000, 0x2000, 0x4000, 0x8000,
      0x10000, 0x20000, 0x40000, 0x80000, 0x100000, 0x200000, 0x400000, 0x800000,
      0x1000000, 0x2000000, 0x4000000, 0x8000000, 0x10000000, 0x20000000, 0x40000000, 0x80000000,
      0x100000000, 0x200000000, 0x400000000, 0x800000000, 0x1000000000, 0x2000000000, 0x4000000000, 0x8000000000,
      0x10000000000, 0x20000000000, 0x40000000000, 0x80000000000, 0x100000000000, 0x200000000000, 0x400000000000, 0x800000000000,
      0x1000000000000, 0x2000000000000, 0x4000000000000, 0x8000000000000, 0x10000000000000, 0x20000000000000, 0x40000000000000, 0x80000000000000,
      0x100000000000000, 0x200000000000000, 0x400000000000000, 0x800000000000000, 0x1000000000000000, 0x2000000000000000, 0x4000000000000000, 0x8000000000000000,
  ];
  static const List<int> _kwD = <int>[
      57, 49, 41, 33, 25, 17, 9, 1, 59, 51, 43, 35, 27, 19, 11, 3,
      61, 53, 45, 37, 29, 21, 13, 5, 63, 55, 47, 39, 31, 23, 15, 7,
      56, 48, 40, 32, 24, 16, 8, 0, 58, 50, 42, 34, 26, 18, 10, 2,
      60, 52, 44, 36, 28, 20, 12, 4, 62, 54, 46, 38, 30, 22, 14, 6,
  ];
  static const List<int> _kwE = <int>[
      31, 0, 1, 2, 3, 4, 4294967295, 4294967295, 3, 4, 5, 6,
      7, 8, 4294967295, 4294967295, 7, 8, 9, 10, 11, 12, 4294967295, 4294967295,
      11, 12, 13, 14, 15, 16, 4294967295, 4294967295, 15, 16, 17, 18,
      19, 20, 4294967295, 4294967295, 19, 20, 21, 22, 23, 24, 4294967295, 4294967295,
      23, 24, 25, 26, 27, 28, 4294967295, 4294967295, 27, 28, 29, 30,
      31, 30, 4294967295, 4294967295,
  ];
  static const List<int> _kwF = <int>[
      14, 4, 3, 15, 2, 13, 5, 3, 13, 14, 6, 9, 11, 2, 0, 5,
      4, 1, 10, 12, 15, 6, 9, 10, 1, 8, 12, 7, 8, 11, 7, 0,
      0, 15, 10, 5, 14, 4, 9, 10, 7, 8, 12, 3, 13, 1, 3, 6,
      15, 12, 6, 11, 2, 9, 5, 0, 4, 2, 11, 14, 1, 7, 8, 13,
      15, 0, 9, 5, 6, 10, 12, 9, 8, 7, 2, 12, 3, 13, 5, 2,
      1, 14, 7, 8, 11, 4, 0, 3, 14, 11, 13, 6, 4, 1, 10, 15,
      3, 13, 12, 11, 15, 3, 6, 0, 4, 10, 1, 7, 8, 4, 11, 14,
      13, 8, 0, 6, 2, 15, 9, 5, 7, 1, 10, 12, 14, 2, 5, 9,
      10, 13, 1, 11, 6, 8, 11, 5, 9, 4, 12, 2, 15, 3, 2, 14,
      0, 6, 13, 1, 3, 15, 4, 10, 14, 9, 7, 12, 5, 0, 8, 7,
      13, 1, 2, 4, 3, 6, 12, 11, 0, 13, 5, 14, 6, 8, 15, 2,
      7, 10, 8, 15, 4, 9, 11, 5, 9, 0, 14, 3, 10, 7, 1, 12,
      7, 10, 1, 15, 0, 12, 11, 5, 14, 9, 8, 3, 9, 7, 4, 8,
      13, 6, 2, 1, 6, 11, 12, 2, 3, 0, 5, 14, 10, 13, 15, 4,
      13, 3, 4, 9, 6, 10, 1, 12, 11, 0, 2, 5, 0, 13, 14, 2,
      8, 15, 7, 4, 15, 1, 10, 7, 5, 6, 12, 11, 3, 8, 9, 14,
      2, 4, 8, 15, 7, 10, 13, 6, 4, 1, 3, 12, 11, 7, 14, 0,
      12, 2, 5, 9, 10, 13, 0, 3, 1, 11, 15, 5, 6, 8, 9, 14,
      14, 11, 5, 6, 4, 1, 3, 10, 2, 12, 15, 0, 13, 2, 8, 5,
      11, 8, 0, 15, 7, 14, 9, 4, 12, 7, 10, 9, 1, 13, 6, 3,
      12, 9, 0, 7, 9, 2, 14, 1, 10, 15, 3, 4, 6, 12, 5, 11,
      1, 14, 13, 0, 2, 8, 7, 13, 15, 5, 4, 10, 8, 3, 11, 6,
      10, 4, 6, 11, 7, 9, 0, 6, 4, 2, 13, 1, 9, 15, 3, 8,
      15, 3, 1, 14, 12, 5, 11, 0, 2, 12, 14, 7, 5, 10, 8, 13,
      4, 1, 3, 10, 15, 12, 5, 0, 2, 11, 9, 6, 8, 7, 6, 9,
      11, 4, 12, 15, 0, 3, 10, 5, 14, 13, 7, 8, 13, 14, 1, 2,
      13, 6, 14, 9, 4, 1, 2, 14, 11, 13, 5, 0, 1, 10, 8, 3,
      0, 11, 3, 5, 9, 4, 15, 2, 7, 8, 12, 15, 10, 7, 6, 12,
      13, 7, 10, 0, 6, 9, 5, 15, 8, 4, 3, 10, 11, 14, 12, 5,
      2, 11, 9, 6, 15, 12, 0, 3, 4, 1, 14, 13, 1, 2, 7, 8,
      1, 2, 12, 15, 10, 4, 0, 3, 13, 14, 6, 9, 7, 8, 9, 6,
      15, 1, 5, 12, 3, 10, 14, 5, 8, 7, 11, 0, 4, 13, 2, 11,
  ];
  static const List<int> _kwG = <int>[
      15, 6, 19, 20, 28, 11, 27, 16, 0, 14, 22, 25, 4, 17, 30, 9,
      1, 7, 23, 13, 31, 26, 2, 8, 18, 12, 29, 5, 21, 10, 3, 24,
  ];
  static const List<int> _kwH = <int>[
      39, 7, 47, 15, 55, 23, 63, 31, 38, 6, 46, 14, 54, 22, 62, 30,
      37, 5, 45, 13, 53, 21, 61, 29, 36, 4, 44, 12, 52, 20, 60, 28,
      35, 3, 43, 11, 51, 19, 59, 27, 34, 2, 42, 10, 50, 18, 58, 26,
      33, 1, 41, 9, 49, 17, 57, 25, 32, 0, 40, 8, 48, 16, 56, 24,
  ];
  static const List<int> _kwI = <int>[
      56, 48, 40, 32, 24, 16, 8, 0, 57, 49, 41, 33, 25, 17, 9, 1,
      58, 50, 42, 34, 26, 18, 10, 2, 59, 51, 43, 35, 62, 54, 46, 38,
      30, 22, 14, 6, 61, 53, 45, 37, 29, 21, 13, 5, 60, 52, 44, 36,
      28, 20, 12, 4, 27, 19, 11, 3,
  ];
  static const List<int> _kwJ = <int>[
      13, 16, 10, 23, 0, 4, 4294967295, 4294967295, 2, 27, 14, 5, 20, 9, 4294967295, 4294967295,
      22, 18, 11, 3, 25, 7, 4294967295, 4294967295, 15, 6, 26, 19, 12, 1, 4294967295, 4294967295,
      40, 51, 30, 36, 46, 54, 4294967295, 4294967295, 29, 39, 50, 44, 32, 47, 4294967295, 4294967295,
      43, 48, 38, 55, 33, 52, 4294967295, 4294967295, 45, 41, 49, 35, 28, 31, 4294967295, 4294967295,
  ];
  static const List<int> _kwK = <int>[
      1, 1, 2, 2, 2, 2, 2, 2, 1, 2, 2, 2, 2, 2, 2, 1,
  ];
  static const List<int> _kwL = <int>[
      0, 1048577, 3145731,
  ];

  static const List<int> _aesSbox = <int>[
      99, 124, 119, 123, 242, 107, 111, 197, 48, 1, 103, 43, 254, 215, 171, 118,
      202, 130, 201, 125, 250, 89, 71, 240, 173, 212, 162, 175, 156, 164, 114, 192,
      183, 253, 147, 38, 54, 63, 247, 204, 52, 165, 229, 241, 113, 216, 49, 21,
      4, 199, 35, 195, 24, 150, 5, 154, 7, 18, 128, 226, 235, 39, 178, 117,
      9, 131, 44, 26, 27, 110, 90, 160, 82, 59, 214, 179, 41, 227, 47, 132,
      83, 209, 0, 237, 32, 252, 177, 91, 106, 203, 190, 57, 74, 76, 88, 207,
      208, 239, 170, 251, 67, 77, 51, 133, 69, 249, 2, 127, 80, 60, 159, 168,
      81, 163, 64, 143, 146, 157, 56, 245, 188, 182, 218, 33, 16, 255, 243, 210,
      205, 12, 19, 236, 95, 151, 68, 23, 196, 167, 126, 61, 100, 93, 25, 115,
      96, 129, 79, 220, 34, 42, 144, 136, 70, 238, 184, 20, 222, 94, 11, 219,
      224, 50, 58, 10, 73, 6, 36, 92, 194, 211, 172, 98, 145, 149, 228, 121,
      231, 200, 55, 109, 141, 213, 78, 169, 108, 86, 244, 234, 101, 122, 174, 8,
      186, 120, 37, 46, 28, 166, 180, 198, 232, 221, 116, 31, 75, 189, 139, 138,
      112, 62, 181, 102, 72, 3, 246, 14, 97, 53, 87, 185, 134, 193, 29, 158,
      225, 248, 152, 17, 105, 217, 142, 148, 155, 30, 135, 233, 206, 85, 40, 223,
      140, 161, 137, 13, 191, 230, 66, 104, 65, 153, 45, 15, 176, 84, 187, 22,
  ];

  static int _kwPerm(List<int> table, int n, int val) {
    int out = 0;
    for (int i = 0; i < n; i++) {
      final idx = table[i];
      if (idx >= 0 && idx < 64 && (_kwC[idx] & val) != 0) {
        out |= _kwC[i];
      }
    }
    return out;
  }

  static List<int> _kwKeySchedule(int keyLong, {required bool decrypt}) {
    int v8 = _kwPerm(_kwI, 56, keyLong);
    final keys = <int>[];
    for (int rnd = 0; rnd < 16; rnd++) {
      final s = _kwK[rnd];
      final mask = _kwL[s];
      final hi = (v8 & mask) << (28 - s);
      final lo = (v8 & ~mask) >>> s;
      v8 = hi | lo;
      keys.add(_kwPerm(_kwJ, 64, v8));
    }
    return decrypt ? keys.reversed.toList(growable: false) : keys;
  }

  static int _kwFeistel(List<int> keys, int blockLong) {
    final m = _kwPerm(_kwD, 64, blockLong);
    int l = m & 0xFFFFFFFF;
    int r = (m >>> 32) & 0xFFFFFFFF;
    for (int rnd = 0; rnd < 16; rnd++) {
      final o = _kwPerm(_kwE, 64, r) ^ keys[rnd];
      int acc = 0;
      // _kwF 按 8 组各 64 个 S-box 值平铺（原始表 f 为 8x64），组索引对应 Python 字节下标顺序
      for (int j = 7; j >= 0; j--) {
        final qb = (o >>> (8 * j)) & 0xFF;
        acc = ((acc << 4) | _kwF[j * 64 + qb]) & 0xFFFFFFFF;
      }
      final fOut = _kwPerm(_kwG, 32, acc);
      final nL = l;
      l = r;
      r = (nL ^ fOut) & 0xFFFFFFFF;
    }
    final comb = (l << 32) | r;
    return _kwPerm(_kwH, 64, comb);
  }

  static int _bytesToLeLong(List<int> b, int start) {
    int v = 0;
    for (int i = 0; i < 8; i++) {
      v |= (b[start + i] & 0xFF) << (8 * i);
    }
    return v;
  }

  static void _writeLeLong(Uint8List out, int offset, int v) {
    for (int i = 0; i < 8; i++) {
      out[offset + i] = (v >>> (8 * i)) & 0xFF;
    }
  }

  static int _leKeyLong(List<int> keyBytes) {
    int kl = 0;
    for (int i = 0; i < 8 && i < keyBytes.length; i++) {
      kl |= (keyBytes[i] & 0xFF) << (8 * i);
    }
    return kl;
  }

  /// 酷我请求加密：key 默认 "kwks&@69"，ECB 且固定多输出一个补零尾块。
  static Uint8List kuwoEncrypt(List<int> data, [String key = 'kwks&@69']) {
    final keys = _kwKeySchedule(_leKeyLong(ascii.encode(key)), decrypt: false);
    final fullBlocks = data.length ~/ 8;
    final out = Uint8List((fullBlocks + 1) * 8);
    for (int b = 0; b < fullBlocks; b++) {
      _writeLeLong(out, b * 8, _kwFeistel(keys, _bytesToLeLong(data, b * 8)));
    }
    final tail = Uint8List(8);
    final rem = data.length % 8;
    for (int i = 0; i < rem; i++) {
      tail[i] = data[fullBlocks * 8 + i];
    }
    _writeLeLong(out, fullBlocks * 8, _kwFeistel(keys, _bytesToLeLong(tail, 0)));
    return out;
  }

  /// 酷我响应解密：key 为请求参数中的 8 位 sx。
  static Uint8List kuwoDecrypt(List<int> data, String key) {
    final keys = _kwKeySchedule(_leKeyLong(ascii.encode(key)), decrypt: true);
    final fullBlocks = data.length ~/ 8;
    final out = Uint8List(fullBlocks * 8);
    for (int b = 0; b < fullBlocks; b++) {
      _writeLeLong(out, b * 8, _kwFeistel(keys, _bytesToLeLong(data, b * 8)));
    }
    return out;
  }

  static int _gmul(int a, int b) {
    int p = 0;
    for (int i = 0; i < 8; i++) {
      if ((b & 1) != 0) p ^= a;
      final hi = a & 0x80;
      a = (a << 1) & 0xFF;
      if (hi != 0) a ^= 0x1B;
      b >>= 1;
    }
    return p;
  }

  static Uint8List _expandAes128Key(List<int> key) {
    const rcon = <int>[0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36];
    final w = Uint8List(176);
    w.setRange(0, 16, key);
    int bytesGenerated = 16;
    int rconIter = 1;
    final temp = Uint8List(4);
    while (bytesGenerated < 176) {
      temp.setRange(0, 4, w, bytesGenerated - 4);
      if (bytesGenerated % 16 == 0) {
        final t0 = temp[0];
        temp[0] = _aesSbox[temp[1]] ^ rcon[rconIter++];
        temp[1] = _aesSbox[temp[2]];
        temp[2] = _aesSbox[temp[3]];
        temp[3] = _aesSbox[t0];
      }
      for (int i = 0; i < 4 && bytesGenerated < 176; i++) {
        w[bytesGenerated] = w[bytesGenerated - 16] ^ temp[i];
        bytesGenerated++;
      }
    }
    return w;
  }

  static Uint8List _aesEncryptBlock(List<int> block, Uint8List rk) {
    final s = Uint8List(16);
    for (int i = 0; i < 16; i++) {
      s[i] = block[i] ^ rk[i];
    }
    for (int round = 1; round <= 10; round++) {
      // SubBytes
      for (int i = 0; i < 16; i++) {
        s[i] = _aesSbox[s[i]];
      }
      // ShiftRows (column-major: index = r + 4*c)
      final shifted = Uint8List(16);
      for (int r = 0; r < 4; r++) {
        for (int c = 0; c < 4; c++) {
          shifted[r + 4 * c] = s[r + 4 * ((c + r) % 4)];
        }
      }
      s.setAll(0, shifted);
      if (round != 10) {
        for (int c = 0; c < 4; c++) {
          final o = 4 * c;
          final a0 = s[o], a1 = s[o + 1], a2 = s[o + 2], a3 = s[o + 3];
          s[o] = _gmul(a0, 2) ^ _gmul(a1, 3) ^ a2 ^ a3;
          s[o + 1] = a0 ^ _gmul(a1, 2) ^ _gmul(a2, 3) ^ a3;
          s[o + 2] = a0 ^ a1 ^ _gmul(a2, 2) ^ _gmul(a3, 3);
          s[o + 3] = _gmul(a0, 3) ^ a1 ^ a2 ^ _gmul(a3, 2);
        }
      }
      final off = round * 16;
      for (int i = 0; i < 16; i++) {
        s[i] ^= rk[off + i];
      }
    }
    return s;
  }

  static Uint8List aes128CbcEncrypt(List<int> data, List<int> key16, List<int> iv16) {
    final padLen = 16 - (data.length % 16);
    final padded = Uint8List(data.length + padLen)..setAll(0, data);
    for (int i = data.length; i < padded.length; i++) {
      padded[i] = padLen;
    }
    final rk = _expandAes128Key(key16);
    final out = Uint8List(padded.length);
    var prev = List<int>.from(iv16);
    for (int off = 0; off < padded.length; off += 16) {
      final block = Uint8List(16);
      for (int i = 0; i < 16; i++) {
        block[i] = padded[off + i] ^ prev[i];
      }
      final enc = _aesEncryptBlock(block, rk);
      out.setRange(off, off + 16, enc);
      prev = enc;
    }
    return out;
  }

  /// 纯 Dart MD5（小写 hex），避免引入第三方依赖
  static String md5Hex(List<int> data) {
    const int mask32 = 0xFFFFFFFF;
    const List<int> shifts = <int>[
      7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
      5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
      4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
      6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
    ];
    final List<int> k = List<int>.generate(64, (int i) {
      return ((sin(i + 1).abs()) * 4294967296.0).floor() & mask32;
    });
    final int msgLen = data.length;
    final int padLen = ((56 - (msgLen + 1) % 64) + 64) % 64;
    final List<int> msg = <int>[...data, 0x80, ...List<int>.filled(padLen, 0)];
    final int bitLen = msgLen * 8;
    for (int i = 0; i < 8; i++) {
      msg.add((bitLen >> (8 * i)) & 0xFF);
    }
    int a0 = 0x67452301;
    int b0 = 0xefcdab89;
    int c0 = 0x98badcfe;
    int d0 = 0x10325476;
    for (int off = 0; off < msg.length; off += 64) {
      final List<int> m = List<int>.generate(16, (int i) {
        final int p = off + i * 4;
        return msg[p] | (msg[p + 1] << 8) | (msg[p + 2] << 16) | (msg[p + 3] << 24);
      });
      int a = a0, b = b0, c = c0, d = d0;
      for (int i = 0; i < 64; i++) {
        int f;
        int g;
        if (i < 16) {
          f = (b & c) | ((~b & mask32) & d);
          g = i;
        } else if (i < 32) {
          f = (d & b) | ((~d & mask32) & c);
          g = (5 * i + 1) % 16;
        } else if (i < 48) {
          f = b ^ c ^ d;
          g = (3 * i + 5) % 16;
        } else {
          f = c ^ (b | (~d & mask32));
          g = (7 * i) % 16;
        }
        final int tmp = d;
        d = c;
        c = b;
        final int sum = (a + f + k[i] + m[g]) & mask32;
        final int rot = shifts[i];
        b = (b + (((sum << rot) | (sum >> (32 - rot))) & mask32)) & mask32;
        a = tmp;
      }
      a0 = (a0 + a) & mask32;
      b0 = (b0 + b) & mask32;
      c0 = (c0 + c) & mask32;
      d0 = (d0 + d) & mask32;
    }
    String hex(int v) {
      final StringBuffer sb = StringBuffer();
      for (int i = 0; i < 4; i++) {
        sb.write(((v >> (8 * i)) & 0xFF).toRadixString(16).padLeft(2, '0'));
      }
      return sb.toString();
    }

    return '${hex(a0)}${hex(b0)}${hex(c0)}${hex(d0)}';
  }

  /// AES-128-ECB + PKCS7（网易云 eapi 通道使用，无 IV）
  static Uint8List aes128EcbEncrypt(List<int> data, List<int> key16) {
    final padLen = 16 - (data.length % 16);
    final padded = Uint8List(data.length + padLen)..setAll(0, data);
    for (int i = data.length; i < padded.length; i++) {
      padded[i] = padLen;
    }
    final rk = _expandAes128Key(key16);
    final out = Uint8List(padded.length);
    for (int off = 0; off < padded.length; off += 16) {
      final block = Uint8List.fromList(padded.sublist(off, off + 16));
      out.setRange(off, off + 16, _aesEncryptBlock(block, rk));
    }
    return out;
  }

  /// 网易云 eapi 通道请求体：params=<大写 HEX>
  /// pathWithApi 形如 /api/login/cellphone（由 URL 的 /eapi/ 换成 /api/）。
  static String netEaseEapiEncode(String pathWithApi, String jsonText) {
    const String eapiKey = 'e82ckenh8dichen8';
    final String digest = md5Hex(
      utf8.encode('nobody${pathWithApi}use${jsonText}md5forencrypt'),
    );
    final String plain = '$pathWithApi-36cd479b6b5-$jsonText-36cd479b6b5-$digest';
    final Uint8List enc = aes128EcbEncrypt(utf8.encode(plain), ascii.encode(eapiKey));
    return enc.map((int b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
  }

  static const List<int> _invSbox = <int>[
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

  static Uint8List _aesDecryptBlock(List<int> block, Uint8List rk) {
    final s = Uint8List.fromList(block);
    void addRoundKey(int round) {
      for (int i = 0; i < 16; i++) {
        s[i] ^= rk[round * 16 + i];
      }
    }

    void invShiftRows() {
      for (int r = 1; r < 4; r++) {
        final row = <int>[s[r], s[r + 4], s[r + 8], s[r + 12]];
        for (int c = 0; c < 4; c++) {
          s[r + 4 * ((c + r) % 4)] = row[c];
        }
      }
    }

    void invSubBytes() {
      for (int i = 0; i < 16; i++) {
        s[i] = _invSbox[s[i]];
      }
    }

    void invMixColumns() {
      for (int c = 0; c < 4; c++) {
        final a0 = s[c * 4], a1 = s[c * 4 + 1], a2 = s[c * 4 + 2], a3 = s[c * 4 + 3];
        s[c * 4] = _gmul(a0, 14) ^ _gmul(a1, 11) ^ _gmul(a2, 13) ^ _gmul(a3, 9);
        s[c * 4 + 1] = _gmul(a0, 9) ^ _gmul(a1, 14) ^ _gmul(a2, 11) ^ _gmul(a3, 13);
        s[c * 4 + 2] = _gmul(a0, 13) ^ _gmul(a1, 9) ^ _gmul(a2, 14) ^ _gmul(a3, 11);
        s[c * 4 + 3] = _gmul(a0, 11) ^ _gmul(a1, 13) ^ _gmul(a2, 9) ^ _gmul(a3, 14);
      }
    }

    addRoundKey(10);
    for (int round = 9; round >= 1; round--) {
      invShiftRows();
      invSubBytes();
      addRoundKey(round);
      invMixColumns();
    }
    invShiftRows();
    invSubBytes();
    addRoundKey(0);
    return s;
  }

  /// AES-128-ECB 解密并去除 PKCS7 填充（网易云 eapi 响应使用）
  static Uint8List aes128EcbDecrypt(List<int> data, List<int> key16) {
    final rk = _expandAes128Key(key16);
    final out = Uint8List((data.length ~/ 16) * 16);
    for (int off = 0; off + 16 <= data.length; off += 16) {
      out.setRange(off, off + 16, _aesDecryptBlock(data.sublist(off, off + 16), rk));
    }
    int padLen = out.isEmpty ? 0 : out[out.length - 1];
    if (padLen <= 0 || padLen > 16) return out;
    return out.sublist(0, out.length - padLen);
  }

  /// 解析网易云 eapi 响应：明文 JSON 原样返回，密文则 AES-ECB 解密
  static String netEaseEapiDecode(List<int> raw) {
    final text = utf8.decode(raw, allowMalformed: true).trim();
    if (text.startsWith('{') || text.startsWith('[')) return text;
    try {
      final plain = aes128EcbDecrypt(raw, ascii.encode('e82ckenh8dichen8'));
      return utf8.decode(plain, allowMalformed: true).trim();
    } catch (_) {
      return text;
    }
  }

  static final BigInt _neModulus = BigInt.parse(
    '00e0b509f6259df8642dbc35662901477df22677ec152b5ff68ace615bb7b725152b3ab17a876aea8a5aa76d2e417629ec4ee341f56135fccf695280104e0312ecbda92557c93870114af6c9d05c4f7f0c3685b7a46bee255932575cce10b424d813cfe4875d3e82047b97ddef52741d546b8e289dc6935b3ece0462db0a22b8e7',
    radix: 16,
  );

  static final Random _rng = Random.secure();

  static String _randomSecKey() {
    const chars = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    return List.generate(16, (_) => chars[_rng.nextInt(chars.length)]).join();
  }

  static Uint8List _neAesB64RawBytes(String text, List<int> key) {
    return aes128CbcEncrypt(
      utf8.encode(text),
      key,
      ascii.encode('0102030405060708'),
    );
  }

  /// 生成网易云 weapi 的 params 与 encSecKey（支持传入固定 secKey 便于测试）。
  static ({String params, String encSecKey}) netEaseWeapiEncode(
    Map<String, dynamic> payload, {
    String? secKey,
  }) {
    final sec = secKey ?? _randomSecKey();
    final text = jsonEncode(payload);
    final p1Bytes = _neAesB64RawBytes(text, ascii.encode('0CoJUm6Qyw8W8jud'));
    final p1 = base64Encode(p1Bytes);
    final p2 = _neAesB64RawBytes(p1, ascii.encode(sec));
    final params = base64Encode(p2);

    final rev = ascii.encode(sec).reversed.toList(growable: false);
    var num = BigInt.zero;
    for (final b in rev) {
      num = (num << 8) | BigInt.from(b);
    }
    final enc = num.modPow(BigInt.from(65537), _neModulus);
    final esk = enc.toRadixString(16).padLeft(256, '0');
    return (params: params, encSecKey: esk);
  }

  static List<int> stripTrailingNuls(List<int> data) {
    int end = data.length;
    while (end > 0 && data[end - 1] == 0) {
      end--;
    }
    return data.sublist(0, end);
  }
}

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// RSA PKCS#1 v1.5 encryption used by the Zhengfang (正方) academic system
/// login page. The page reads `modulus` / `exponent` (Base64) from
/// `xtgl/login_getPublicKey.html`, encrypts the UTF-8 password with
/// RSAKey.encrypt and sends the Base64 cipher text as `mm`.
class ZfCrypto {
  const ZfCrypto._();

  static String encryptPassword(
    String password, {
    required String modulus,
    required String exponent,
  }) {
    final n = _bigIntFromBase64(modulus);
    final e = _bigIntFromBase64(exponent);
    if (n <= BigInt.zero || e <= BigInt.zero) {
      throw const FormatException('invalid public key');
    }
    final keyLength = (n.bitLength + 7) ~/ 8;
    final message = Uint8List.fromList(utf8.encode(password));
    if (keyLength < 12 || message.length > keyLength - 11) {
      throw const FormatException('password too long');
    }
    final block = Uint8List(keyLength);
    var offset = 0;
    block[offset++] = 0x00;
    block[offset++] = 0x02;
    final random = Random.secure();
    final paddingLength = keyLength - message.length - 3;
    for (var i = 0; i < paddingLength; i++) {
      var byte = 0;
      while (byte == 0) {
        byte = random.nextInt(256);
      }
      block[offset++] = byte;
    }
    block[offset++] = 0x00;
    block.setRange(offset, offset + message.length, message);

    final c = _bigIntFromBytes(block).modPow(e, n);
    final output = Uint8List(keyLength);
    var value = c;
    for (var i = keyLength - 1; i >= 0; i--) {
      output[i] = (value & BigInt.from(0xff)).toInt();
      value = value >> 8;
    }
    return base64.encode(output);
  }

  /// Extracts the RSA modulus and exponent (Base64, without leading zero
  /// bytes) from a PEM `PUBLIC KEY` (SubjectPublicKeyInfo) block, as returned
  /// by the school's CAS endpoint `/cas/jwt/publicKey`.
  static ({String modulus, String exponent}) rsaFromPublicKeyPem(String pem) {
    final body = pem
        .replaceAll(RegExp(r'-----[^-]+-----'), '')
        .replaceAll(RegExp(r'\s+'), '');
    if (body.isEmpty) throw const FormatException('empty public key');
    final der = base64.decode(base64.normalize(body));
    var pos = 0;
    ({int tag, int start, int length}) header() {
      if (pos + 2 > der.length) throw const FormatException('truncated key');
      final tag = der[pos++];
      var length = der[pos++];
      if (length & 0x80 != 0) {
        final count = length & 0x7f;
        if (count == 0 || count > 4 || pos + count > der.length) {
          throw const FormatException('invalid key length');
        }
        length = 0;
        for (var i = 0; i < count; i++) {
          length = (length << 8) | der[pos++];
        }
      }
      if (pos + length > der.length) {
        throw const FormatException('truncated key');
      }
      final start = pos;
      return (tag: tag, start: start, length: length);
    }

    final outer = header();
    if (outer.tag != 0x30) throw const FormatException('not a public key');
    pos = outer.start;
    final algorithm = header();
    if (algorithm.tag != 0x30) throw const FormatException('not a public key');
    pos = algorithm.start + algorithm.length;
    final bitString = header();
    if (bitString.tag != 0x03 || bitString.length < 2) {
      throw const FormatException('not a public key');
    }
    pos = bitString.start + 1; // unused-bits byte
    final sequence = header();
    if (sequence.tag != 0x30) throw const FormatException('not an RSA key');
    pos = sequence.start;

    List<int> readInteger() {
      final t = header();
      if (t.tag != 0x02 || t.length == 0) {
        throw const FormatException('invalid integer');
      }
      final bytes = der.sublist(t.start, t.start + t.length);
      pos = t.start + t.length;
      var i = 0;
      while (i < bytes.length - 1 && bytes[i] == 0) {
        i++;
      }
      return bytes.sublist(i);
    }

    final modulus = readInteger();
    final exponent = readInteger();
    return (modulus: base64.encode(modulus), exponent: base64.encode(exponent));
  }

  static BigInt _bigIntFromBase64(String value) {
    final normalized = value.trim().replaceAll(RegExp(r'\s+'), '');
    if (normalized.isEmpty) throw const FormatException('empty key');
    final padded = base64.normalize(normalized);
    return _bigIntFromBytes(base64.decode(padded));
  }

  static BigInt _bigIntFromBytes(List<int> bytes) {
    var result = BigInt.zero;
    for (final byte in bytes) {
      result = (result << 8) | BigInt.from(byte & 0xff);
    }
    return result;
  }
}

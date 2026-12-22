import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:newclass/data/zf_crypto.dart';

BigInt _fromBytes(List<int> bytes) {
  var result = BigInt.zero;
  for (final byte in bytes) {
    result = (result << 8) | BigInt.from(byte & 0xff);
  }
  return result;
}

BigInt _fromB64(String value) => _fromBytes(base64.decode(value));

void main() {
  // Throwaway 1024-bit test key generated only for this unit test.
  const modulus =
      '1X9SGzlLW/P6zuFXbLEG4a69DNb8kIbMlASEmnQytaJGVnYawmRlt+Kp1TSAHhQtPf8Fwudv4expBjWJsU2sGpq88FcoQX4Y3iHA8bE75mkbzH12cMUNQY8lKC7R7Yb1r0qFapK0K6XQMePSEej8SVFkzphqzGJVFxaZyzAJr90=';
  const exponent = 'AQAB';
  const privateExponent =
      'a4xl2hz0n2+6arkNh01uQAX8ahlqxYuCRxY3jm72lJUYhbmdJUvaCdX+4848s+pKGC79wf9AVzj2dxBFOrH7/cdFDIF3Ttgcbq8NMNAUWo9dlHrAhnuSMPBmtBh3DheAECaKl5Ek4GPUz1zhOcFP7xaUZi7erxoUBMlL+rGDd6k=';

  test('RSA PKCS#1 v1.5 cipher text decrypts back to the UTF-8 password', () {
    const password = 'Zq@2026密码';
    final cipher = ZfCrypto.encryptPassword(
      password,
      modulus: modulus,
      exponent: exponent,
    );
    final cipherBytes = base64.decode(cipher);
    expect(cipherBytes.length, 128);

    final n = _fromB64(modulus);
    final d = _fromB64(privateExponent);
    final em = _fromBytes(cipherBytes).modPow(d, n);
    final block = Uint8List(128);
    var value = em;
    for (var i = 127; i >= 0; i--) {
      block[i] = (value & BigInt.from(0xff)).toInt();
      value = value >> 8;
    }
    expect(block[0], 0);
    expect(block[1], 2);
    final separator = block.indexOf(0, 2);
    expect(separator, greaterThanOrEqualTo(10));
    expect(utf8.decode(block.sublist(separator + 1)), password);
  });

  test('extracts RSA modulus and exponent from the CAS PEM public key', () {
    const pem =
        '-----BEGIN PUBLIC KEY-----\n'
        'MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAsRpg0c0Zfu6C99dycp1jYa8SpYguGd/Haco7Og6u/lK6nXK6vmEDWv5Ptj6ygTIbeDbQRt5ZMgo2otBrfMESEYfDPqJwaJ/ZxSK/Y8Ke1dbLk2NiiNkC2826qcqKNfDzlPSle3RbCXOTPADZyIUEqAz+7l7qAW99esQw5IoVOgJ9DtmbEKDd5o0VoROa+o9O+R4vfbcQM5i+hzyWHNISsBaWA2BW8ffpqpnzf/wXLa3fUwnEHnU2FE/YUbBHpXbJeAu9ePF7SF0rZjs/hcllLrmy9wILyZABWvrRCTw2M5LUUS1Gk8/Ae6mMwPJ4UUa/tu8w7F0g6yrIZfaF1wWJSwIDAQAB\n'
        '-----END PUBLIC KEY-----';
    final key = ZfCrypto.rsaFromPublicKeyPem(pem);
    expect(base64.decode(key.modulus).length, 256);
    expect(key.exponent, 'AQAB');
    final cipher = ZfCrypto.encryptPassword(
      'Test@1234',
      modulus: key.modulus,
      exponent: key.exponent,
    );
    expect(base64.decode(cipher).length, 256);
  });

  test('padding is randomised', () {
    final a = ZfCrypto.encryptPassword(
      'secret',
      modulus: modulus,
      exponent: exponent,
    );
    final b = ZfCrypto.encryptPassword(
      'secret',
      modulus: modulus,
      exponent: exponent,
    );
    expect(a, isNot(equals(b)));
  });
}

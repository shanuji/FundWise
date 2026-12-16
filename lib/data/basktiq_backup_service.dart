import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Password-protected, authenticated BasktIQ database backup container.
class BasktIqBackupService {
  static const _format = 'BASKTIQ_ENCRYPTED_BACKUP';
  static const _version = 1;
  static const _iterations = 210000;
  static const _minimumPasswordLength = 10;

  final Pbkdf2 _kdf = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: _iterations,
    bits: 256,
  );
  final AesGcm _cipher = AesGcm.with256bits();

  Future<Uint8List> encrypt(Uint8List plaintext, String password) async {
    _validatePassword(password);
    if (plaintext.isEmpty) {
      throw ArgumentError.value(plaintext, 'plaintext', 'Backup data is empty.');
    }
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final nonce = await _cipher.newNonce();
    final key = await _deriveKey(password, salt);
    final box = await _cipher.encrypt(
      plaintext,
      secretKey: key,
      nonce: nonce,
    );
    final envelope = <String, Object?>{
      'format': _format,
      'version': _version,
      'kdf': 'PBKDF2-HMAC-SHA256',
      'iterations': _iterations,
      'cipher': 'AES-256-GCM',
      'salt': base64Encode(salt),
      'nonce': base64Encode(nonce),
      'ciphertext': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes),
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(envelope)));
  }

  Future<Uint8List> decrypt(Uint8List backup, String password) async {
    _validatePassword(password);
    try {
      final decoded = jsonDecode(utf8.decode(backup));
      if (decoded is! Map<String, dynamic> ||
          decoded['format'] != _format ||
          decoded['version'] != _version ||
          decoded['kdf'] != 'PBKDF2-HMAC-SHA256' ||
          decoded['iterations'] != _iterations ||
          decoded['cipher'] != 'AES-256-GCM') {
        throw const FormatException('Unsupported or invalid BasktIQ backup format.');
      }
      final salt = base64Decode(decoded['salt'] as String);
      final nonce = base64Decode(decoded['nonce'] as String);
      final ciphertext = base64Decode(decoded['ciphertext'] as String);
      final mac = base64Decode(decoded['mac'] as String);
      if (salt.length != 16 || nonce.length != 12 || mac.length != 16 || ciphertext.isEmpty) {
        throw const FormatException('Backup encryption metadata is invalid.');
      }
      final key = await _deriveKey(password, salt);
      final plaintext = await _cipher.decrypt(
        SecretBox(ciphertext, nonce: nonce, mac: Mac(mac)),
        secretKey: key,
      );
      return Uint8List.fromList(plaintext);
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Incorrect password or damaged backup file.');
    }
  }

  Future<SecretKey> _deriveKey(String password, List<int> salt) =>
      _kdf.deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);

  void _validatePassword(String password) {
    if (password.length < _minimumPasswordLength) {
      throw ArgumentError('Use a backup password with at least 10 characters.');
    }
  }
}
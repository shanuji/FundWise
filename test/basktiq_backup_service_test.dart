import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:basktiq/data/basktiq_backup_service.dart';

void main() {
  final service = BasktIqBackupService();

  test('encrypted backup round-trips and does not expose database text', () async {
    final source = Uint8List.fromList('private ledger rows'.codeUnits);
    final encrypted = await service.encrypt(source, 'correct horse battery');
    expect(String.fromCharCodes(encrypted), isNot(contains('private ledger rows')));
    expect(await service.decrypt(encrypted, 'correct horse battery'), source);
  });

  test('wrong password cannot decrypt a backup', () async {
    final encrypted = await service.encrypt(
      Uint8List.fromList([1, 2, 3, 4]),
      'correct horse battery',
    );
    await expectLater(
      service.decrypt(encrypted, 'incorrect horse battery'),
      throwsFormatException,
    );
  });

  test('rejects weak passwords and malformed backup data', () async {
    await expectLater(
      service.encrypt(Uint8List.fromList([1]), 'short'),
      throwsArgumentError,
    );
    await expectLater(
      service.decrypt(Uint8List.fromList([1, 2, 3]), 'correct horse battery'),
      throwsFormatException,
    );
  });
}
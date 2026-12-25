import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance_ai/core/offline/sync_pause_store.dart';

void main() {
  test('pause is the default and persists across independent readers',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('finance-pause-test-');
    try {
      final first =
          FileSyncPauseStore(directoryProvider: () async => directory);
      final worker =
          FileSyncPauseStore(directoryProvider: () async => directory);
      expect(await first.isPaused(), isTrue);
      expect(await worker.isPaused(), isTrue);
      await first.setPaused(false);
      expect(await worker.isPaused(), isFalse);
      await first.setPaused(true);
      expect(await worker.isPaused(), isTrue);
      await File('${directory.path}/diagnostic_sync_pause_v1.txt')
          .writeAsString('invalid');
      expect(await worker.isPaused(), isTrue);
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('unavailable settings fail closed', () async {
    final store = FileSyncPauseStore(
        directoryProvider: () async => throw StateError('unavailable'));
    expect(await store.isPaused(), isTrue);
  });
}

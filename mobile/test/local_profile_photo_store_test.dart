import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance_ai/core/profile/local_profile_photo_store.dart';

void main() {
  late Directory directory;
  late LocalProfilePhotoStore store;
  // Synthetic JPEG signatures; these tests exercise file persistence.
  final first = Uint8List.fromList([0xff, 0xd8, 0xff, 1]);
  final second = Uint8List.fromList([0xff, 0xd8, 0xff, 2]);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('local-profile-test-');
    store = LocalProfilePhotoStore(directory: () async => directory);
  });

  tearDown(() async {
    store.dispose();
    await directory.delete(recursive: true);
  });

  test('accounts have independent photos and survive store recreation',
      () async {
    await store.save('account-a', first);
    expect(await store.photo('account-b'), isNull);
    await store.save('account-b', second);
    final restarted = LocalProfilePhotoStore(directory: () async => directory);
    try {
      expect(await (await restarted.photo('account-a'))!.readAsBytes(), first);
      expect(await (await restarted.photo('account-b'))!.readAsBytes(), second);
    } finally {
      restarted.dispose();
    }
  });

  test('replacement and removal affect only the selected account', () async {
    await store.save('account-a', first);
    await store.save('account-b', first);
    await store.save('account-a', second);
    expect(await (await store.photo('account-a'))!.readAsBytes(), second);
    await store.remove('account-a');
    expect(await store.photo('account-a'), isNull);
    expect(await (await store.photo('account-b'))!.readAsBytes(), first);
  });

  test('missing files and invalid images are handled', () async {
    await store.save('account-a', first);
    await (await store.photo('account-a'))!.delete();
    expect(await store.photo('account-a'), isNull);
    await store.remove('account-a');
    await expectLater(store.save('account-a', Uint8List.fromList([1, 2, 3])),
        throwsFormatException);
    expect(await store.photo('account-a'), isNull);
  });
}

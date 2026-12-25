import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

abstract interface class SyncPauseStore {
  Future<bool> isPaused();
  Future<void> setPaused(bool paused);
}

class PendingOperationProtected implements Exception {
  const PendingOperationProtected();
  static const message =
      'هذا السجل لديه عملية معلقة محفوظة للمراجعة. استأنف المزامنة قبل تعديله أو حذفه.';
}

/// Separate from the encrypted finance database. Missing or unreadable settings
/// always pause sync, including in a freshly started background engine.
class FileSyncPauseStore implements SyncPauseStore {
  FileSyncPauseStore({Future<Directory> Function()? directoryProvider})
      : _directoryProvider =
            directoryProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directoryProvider;

  Future<File> _file() async {
    final directory = await _directoryProvider();
    return File(path.join(directory.path, 'diagnostic_sync_pause_v1.txt'));
  }

  @override
  Future<bool> isPaused() async {
    try {
      return (await (await _file()).readAsString()) != 'manually_resumed_v1';
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> setPaused(bool paused) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final temporary =
        File('${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
    await temporary.writeAsString(paused ? 'paused_v1' : 'manually_resumed_v1',
        flush: true);
    await temporary.rename(file.path);
  }
}

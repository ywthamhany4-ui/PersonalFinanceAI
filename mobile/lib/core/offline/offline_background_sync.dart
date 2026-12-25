import 'dart:ui';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../../firebase_options.dart';
import 'offline_finance_service.dart';
import 'offline_sync_scheduler.dart';
import 'offline_store.dart';
import 'sync_pause_store.dart';

const offlineSyncTaskName = 'personalFinanceOfflineSync';

bool backgroundSyncUserMatches(String? expectedUid, String? currentUid) =>
    expectedUid != null && expectedUid.isNotEmpty && currentUid == expectedUid;

class AndroidOfflineSyncScheduler implements OfflineSyncScheduler {
  const AndroidOfflineSyncScheduler();

  static Future<void> initialize() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      await Workmanager().initialize(offlineSyncCallbackDispatcher);
    }
  }

  @override
  Future<void> schedule(String uid) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    await Workmanager().registerOneOffTask(
      'finance-sync-${_stableUidHash(uid)}',
      offlineSyncTaskName,
      inputData: {'firebaseUid': uid},
      constraints: Constraints(networkType: NetworkType.connected),
      backoffPolicy: BackoffPolicy.exponential,
      backoffPolicyDelay: const Duration(seconds: 30),
      existingWorkPolicy: ExistingWorkPolicy.update,
    );
  }

  static int _stableUidHash(String value) {
    var hash = 0x811c9dc5;
    for (final byte in value.codeUnits) {
      hash = ((hash ^ byte) * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }
}

@pragma('vm:entry-point')
void offlineSyncCallbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task != offlineSyncTaskName) return true;
    try {
      WidgetsFlutterBinding.ensureInitialized();
      DartPluginRegistrant.ensureInitialized();
      // A queued worker must exit successfully while paused, without opening
      // the finance database or asking WorkManager to retry.
      if (await FileSyncPauseStore().isPaused()) return true;
      await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform);
      final expectedUid = inputData?['firebaseUid'] as String?;
      final user = await FirebaseAuth.instance.authStateChanges().first.timeout(
            const Duration(seconds: 20),
          );
      if (!backgroundSyncUserMatches(expectedUid, user?.uid)) {
        return true;
      }
      if (!backgroundSyncUserMatches(
          expectedUid, FirebaseAuth.instance.currentUser?.uid)) {
        return true;
      }
      final store = await OfflineStore.open(backgroundWorker: true);
      final service = OfflineFinanceService(
        store: store,
        backgroundWorker: true,
        authUidChanges: () =>
            FirebaseAuth.instance.authStateChanges().map((user) => user?.uid),
        uidReader: () => backgroundSyncUserMatches(
                expectedUid, FirebaseAuth.instance.currentUser?.uid)
            ? expectedUid
            : null,
        tokenReader: (uid) async {
          final active = FirebaseAuth.instance.currentUser;
          if (uid != expectedUid || active?.uid != expectedUid) return null;
          return active?.getIdToken();
        },
      )..isOnline = true;
      try {
        await service.syncNow();
        if (await FileSyncPauseStore().isPaused()) return true;
        if (service.hasClosedDatabaseError) {
          return true;
        }
        if (!backgroundSyncUserMatches(
            expectedUid, FirebaseAuth.instance.currentUser?.uid)) {
          return true;
        }
        if (service.lastError != null) {
          return false;
        }
        return await store.pendingCount(expectedUid!) == 0;
      } finally {
        await service.shutdown();
        await store.close();
      }
    } catch (error, stackTrace) {
      final type = error.runtimeType.toString().toLowerCase();
      if (type.contains('databaseexception') || type.contains('sqlite')) {
        OfflineStore.logDatabaseFailure('background_sync',
            'offline_outbox/offline_sync_lock', error, stackTrace);
      }
      if (error.toString().toLowerCase().contains('database_closed')) {
        // A closed handle cannot recover by retrying this same WorkManager run.
        // Foreground startup will open a fresh connection and retry the durable outbox.
        return true;
      }
      return false;
    }
  });
}

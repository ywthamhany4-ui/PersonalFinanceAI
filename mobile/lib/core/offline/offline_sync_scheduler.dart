abstract interface class OfflineSyncScheduler {
  Future<void> schedule(String uid);
}

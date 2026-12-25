import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance_ai/core/validation/finance_validation.dart';

Map<String, Object?> pending({Object? localId = 7, Object? timestamp}) => {
      'entity': 'transaction',
      'action': 'delete',
      'local_id': localId,
      'base_updated_at': timestamp,
      'payload_json': '{}',
    };

void main() {
  test('linked remote ID still requires server verification', () {
    final result = summarizePendingValidation(
        pending(timestamp: '2026-12-25T14:28:00.123456Z'), [],
        localLookupPerformed: true,
        localTransaction: {'local_id': 7, 'remote_id': 42});
    expect(result.status, 'needs_server');
    expect(result.deleteChecks,
        [DeleteCheck.remotePresent, DeleteCheck.needsServer]);
    expect(result.issues, isEmpty);
  });

  test('missing remote ID and missing local row are distinguished', () {
    for (final remoteId in [null, 0, -1, '42']) {
      final result = summarizePendingValidation(pending(), [],
          localLookupPerformed: true,
          localTransaction: {'local_id': 7, 'remote_id': remoteId});
      expect(result.deleteChecks, contains(DeleteCheck.remoteMissing));
      expect(result.deleteChecks, contains(DeleteCheck.needsServer));
    }
    final missing =
        summarizePendingValidation(pending(), [], localLookupPerformed: true);
    expect(missing.deleteChecks, contains(DeleteCheck.localMissing));
    final mismatched = summarizePendingValidation(pending(), [],
        localLookupPerformed: true,
        localTransaction: {'local_id': 8, 'remote_id': 42});
    expect(mismatched.deleteChecks, contains(DeleteCheck.localMissing));
  });

  test('invalid local ID and unavailable lookup are reported separately', () {
    expect(summarizePendingValidation(pending(localId: null), []).deleteChecks,
        contains(DeleteCheck.invalidLocalId));
    expect(summarizePendingValidation(pending(), []).deleteChecks,
        contains(DeleteCheck.lookupUnavailable));
  });

  test('optional timestamp is checked without claiming deletion succeeded', () {
    for (final timestamp in [
      'bad',
      '2026-02-31T12:00:00Z',
      '2026-12-25T25:00:00Z',
      '2026-12-25T12:00:00+25:00',
      123
    ]) {
      final result = summarizePendingValidation(
          pending(timestamp: timestamp), [],
          localLookupPerformed: true,
          localTransaction: {'local_id': 7, 'remote_id': 42});
      expect(result.deleteChecks, contains(DeleteCheck.invalidTimestamp));
      expect(result.deleteChecks, contains(DeleteCheck.needsServer));
    }
    for (final timestamp in [
      null,
      '2026-12-25T12:00:00',
      '2026-12-25T12:00:00+02:00'
    ]) {
      final result = summarizePendingValidation(
          pending(timestamp: timestamp), [],
          localLookupPerformed: true,
          localTransaction: {'local_id': 7, 'remote_id': 42});
      expect(
          result.deleteChecks, isNot(contains(DeleteCheck.invalidTimestamp)));
      expect(result.status, 'needs_server');
    }
  });
}

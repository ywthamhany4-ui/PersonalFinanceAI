import 'dart:convert';

import '../../models/finance_category.dart';

enum FinanceIssue {
  amount,
  transactionType,
  category,
  categoryMismatch,
  categoryRejected,
  categoryCatalogUnavailable,
  date,
  note,
  noteTooLong,
  period,
  other,
}

extension FinanceIssueMessage on FinanceIssue {
  String get arabic => switch (this) {
        FinanceIssue.amount =>
          'أدخل مبلغًا موجبًا لا يتجاوز الحد المسموح، بمنزلتين عشريتين.',
        FinanceIssue.transactionType =>
          'اختر نوعًا صحيحًا للمعاملة، دخل أو مصروف.',
        FinanceIssue.category => 'التصنيف غير متاح. اختر تصنيفًا صالحًا.',
        FinanceIssue.categoryMismatch => 'التصنيف لا يطابق النوع المطلوب.',
        FinanceIssue.categoryRejected =>
          'التصنيف غير متاح أو لا يطابق النوع المطلوب. اختر تصنيفًا مناسبًا.',
        FinanceIssue.categoryCatalogUnavailable =>
          'لا توجد نسخة محلية من التصنيفات. اتصل بالخادم لتحديثها أولًا.',
        FinanceIssue.date => 'أدخل تاريخًا صحيحًا.',
        FinanceIssue.note => 'وصف المعاملة غير صالح.',
        FinanceIssue.noteTooLong => 'يجب ألا يتجاوز الوصف 500 حرف.',
        FinanceIssue.period => 'اختر شهرًا وسنة صالحين للميزانية.',
        FinanceIssue.other =>
          'بعض البيانات غير صالحة. راجع الحقول وحاول مجددًا.',
      };
}

class FinanceValidationException implements Exception {
  const FinanceValidationException(this.issue);
  final FinanceIssue issue;
  @override
  String toString() => issue.arabic;
}

bool _validAmount(Object? value) {
  if (value is! String && value is! num) return false;
  final text = value.toString();
  if (!RegExp(r'^\d{1,10}(\.\d{1,2})?$').hasMatch(text)) return false;
  final amount = double.tryParse(text);
  return amount != null &&
      amount.isFinite &&
      amount > 0 &&
      amount <= 9999999999.99;
}

bool _validDate(Object? value) {
  if (value is! String) return false;
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) return false;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  if (year < 1 || month < 1 || month > 12 || day < 1 || day > 31) return false;
  final date = DateTime.utc(year, month, day);
  return date.year == year && date.month == month && date.day == day;
}

FinanceIssue? _categoryIssue(
    Object? id, String type, List<FinanceCategory> categories) {
  if (id is! int || id <= 0) return FinanceIssue.category;
  if (categories.isEmpty) return FinanceIssue.categoryCatalogUnavailable;
  final matches = categories.where((category) => category.id == id);
  if (matches.isEmpty) return FinanceIssue.category;
  if (matches.first.type != type) return FinanceIssue.categoryMismatch;
  return null;
}

List<FinanceIssue> validateTransactionPayload(
    Map<String, Object?> payload, List<FinanceCategory> categories) {
  final issues = <FinanceIssue>[];
  if (!_validAmount(payload['amount'])) issues.add(FinanceIssue.amount);
  final type = payload['type'];
  if (type != 'income' && type != 'expense') {
    issues.add(FinanceIssue.transactionType);
  } else {
    final issue =
        _categoryIssue(payload['category_id'], type as String, categories);
    if (issue != null) issues.add(issue);
  }
  if (!_validDate(payload['transaction_date'])) issues.add(FinanceIssue.date);
  final note = payload['note'];
  if (note != null && note is! String) {
    issues.add(FinanceIssue.note);
  } else if (note is String && note.runes.length > 500) {
    issues.add(FinanceIssue.noteTooLong);
  }
  return issues;
}

List<FinanceIssue> validateBudgetPayload(
    Map<String, Object?> payload, List<FinanceCategory> categories) {
  final issues = <FinanceIssue>[];
  if (!_validAmount(payload['amount'])) issues.add(FinanceIssue.amount);
  final month = payload['month'];
  final year = payload['year'];
  if (month is! int ||
      month < 1 ||
      month > 12 ||
      year is! int ||
      year < 2020 ||
      year > 2100) {
    issues.add(FinanceIssue.period);
  }
  if (payload['category_id'] != null) {
    final issue = _categoryIssue(payload['category_id'], 'expense', categories);
    if (issue != null) issues.add(issue);
  }
  return issues;
}

/// Converts only recognized response shapes to local messages. Never returns server text.
FinanceIssue validationIssueFromResponse(Object? data, {String? code}) {
  if (code == 'category_unavailable') return FinanceIssue.category;
  if (code == 'category_type_mismatch') return FinanceIssue.categoryMismatch;
  if (data is! Map) return FinanceIssue.other;
  final detail = data['detail'];
  if (detail is String) {
    if (detail == 'Invalid category for transaction type') {
      return FinanceIssue.categoryRejected;
    }
    if (detail == 'Budget category must be an available expense category') {
      return FinanceIssue.categoryRejected;
    }
  }
  if (detail is List) {
    for (final entry in detail) {
      if (entry is! Map || entry['loc'] is! List) continue;
      final loc = entry['loc'] as List;
      if (loc.contains('amount')) return FinanceIssue.amount;
      if (loc.contains('category_id')) return FinanceIssue.category;
      if (loc.contains('transaction_date') ||
          loc.contains('expected_updated_at')) {
        return FinanceIssue.date;
      }
      if (loc.contains('type')) return FinanceIssue.transactionType;
      if (loc.contains('note')) {
        return entry['type'] == 'string_too_long'
            ? FinanceIssue.noteTooLong
            : FinanceIssue.note;
      }
      if (loc.contains('month') || loc.contains('year')) {
        return FinanceIssue.period;
      }
    }
  }
  return FinanceIssue.other;
}

enum DeleteCheck {
  remotePresent,
  remoteMissing,
  localMissing,
  invalidLocalId,
  invalidTimestamp,
  lookupUnavailable,
  needsServer,
}

extension DeleteCheckMessage on DeleteCheck {
  String get arabic => switch (this) {
        DeleteCheck.remotePresent => 'المعرّف البعيد موجود محليًا.',
        DeleteCheck.remoteMissing => 'المعرّف البعيد مفقود أو غير صالح.',
        DeleteCheck.localMissing => 'السجل المحلي المرتبط غير موجود.',
        DeleteCheck.invalidLocalId => 'المعرّف المحلي غير صالح.',
        DeleteCheck.invalidTimestamp => 'تاريخ التحديث المحفوظ غير صالح.',
        DeleteCheck.lookupUnavailable => 'تعذر التحقق من الربط المحلي.',
        DeleteCheck.needsServer => 'تحتاج العملية إلى تحقق من الخادم.',
      };
}

bool _validUpdateTimestamp(Object? value) {
  if (value is! String) return false;
  final match = RegExp(
          r'^(\d{4}-\d{2}-\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.\d{1,6})?(?:Z|[+-](\d{2}):(\d{2}))?$')
      .firstMatch(value);
  if (match == null || !_validDate(match[1])) return false;
  if (int.parse(match[2]!) > 23 ||
      int.parse(match[3]!) > 59 ||
      int.parse(match[4]!) > 59) {
    return false;
  }
  if (match[5] != null &&
      (int.parse(match[5]!) > 23 || int.parse(match[6]!) > 59)) {
    return false;
  }
  return DateTime.tryParse(value) != null;
}

class PendingValidationSummary {
  const PendingValidationSummary(this.operation, this.status, this.issues,
      {this.deleteChecks = const []});
  final String operation;
  final String status;
  final List<FinanceIssue> issues;
  final List<DeleteCheck> deleteChecks;
}

/// Produces a read-only summary without returning IDs, amounts, dates or notes.
PendingValidationSummary summarizePendingValidation(
    Map<String, Object?> row, List<FinanceCategory> categories,
    {Map<String, Object?>? localTransaction,
    bool localLookupPerformed = false}) {
  final entity = row['entity'];
  final action = row['action'];
  if ((entity != 'transaction' && entity != 'budget') ||
      (action != 'create' && action != 'update' && action != 'delete')) {
    return const PendingValidationSummary(
        'unknown', 'unreadable', [FinanceIssue.other]);
  }
  final operation = '$entity.$action';
  if (entity == 'transaction' && action == 'delete') {
    final checks = <DeleteCheck>[];
    final localId = row['local_id'];
    if (localId is! int || localId <= 0) {
      checks.add(DeleteCheck.invalidLocalId);
    } else if (!localLookupPerformed) {
      checks.add(DeleteCheck.lookupUnavailable);
    } else if (localTransaction == null ||
        localTransaction['local_id'] != localId) {
      checks.add(DeleteCheck.localMissing);
    } else {
      final remoteId = localTransaction['remote_id'];
      checks.add(remoteId is int && remoteId > 0
          ? DeleteCheck.remotePresent
          : DeleteCheck.remoteMissing);
    }
    final timestamp = row['base_updated_at'];
    if (timestamp != null && !_validUpdateTimestamp(timestamp)) {
      checks.add(DeleteCheck.invalidTimestamp);
    }
    checks.add(DeleteCheck.needsServer);
    return PendingValidationSummary(operation, 'needs_server', const [],
        deleteChecks: List.unmodifiable(checks));
  }
  if (action == 'delete') {
    return PendingValidationSummary(operation, 'not_applicable', const []);
  }
  Object? decoded;
  try {
    decoded = jsonDecode(row['payload_json'] as String);
  } catch (_) {
    return PendingValidationSummary(
        operation, 'unreadable', const [FinanceIssue.other]);
  }
  if (decoded is! Map<String, dynamic>) {
    return PendingValidationSummary(
        operation, 'unreadable', const [FinanceIssue.other]);
  }
  final issues = entity == 'transaction'
      ? validateTransactionPayload(decoded, categories)
      : validateBudgetPayload(decoded, categories);
  final status = issues.isEmpty
      ? 'valid_locally'
      : issues.every(
              (issue) => issue == FinanceIssue.categoryCatalogUnavailable)
          ? 'needs_catalog'
          : 'invalid_locally';
  return PendingValidationSummary(operation, status, List.unmodifiable(issues));
}

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance_ai/core/network/api_client.dart';
import 'package:personal_finance_ai/core/validation/finance_validation.dart';
import 'package:personal_finance_ai/models/finance_category.dart';

const categories = [
  FinanceCategory(id: 1, name: 'دخل', type: 'income'),
  FinanceCategory(id: 2, name: 'مصروف', type: 'expense'),
];

Map<String, Object?> transaction({
  Object? amount = '12.34',
  Object? type = 'expense',
  Object? category = 2,
  Object? date = '2026-12-25',
  Object? note,
}) =>
    {
      'amount': amount,
      'type': type,
      'category_id': category,
      'transaction_date': date,
      'note': note
    };

void main() {
  test('amounts must be positive and fit the backend decimal limit', () {
    for (final amount in ['-1.00', '0.00', '10000000000.00', 'NaN', '1.234']) {
      expect(
          validateTransactionPayload(transaction(amount: amount), categories),
          contains(FinanceIssue.amount));
      expect(
          validateBudgetPayload(
              {'amount': amount, 'month': 12, 'year': 2026}, categories),
          contains(FinanceIssue.amount));
    }
    expect(
        validateTransactionPayload(
            transaction(amount: '9999999999.99'), categories),
        isEmpty);
  });

  test('transaction types and category membership are checked', () {
    expect(validateTransactionPayload(transaction(), categories), isEmpty);
    expect(
        validateTransactionPayload(
            transaction(type: 'income', category: 1), categories),
        isEmpty);
    expect(validateTransactionPayload(transaction(type: 'other'), categories),
        contains(FinanceIssue.transactionType));
    expect(validateTransactionPayload(transaction(category: null), categories),
        contains(FinanceIssue.category));
    expect(validateTransactionPayload(transaction(category: 99), categories),
        contains(FinanceIssue.category));
    expect(validateTransactionPayload(transaction(category: 1), categories),
        contains(FinanceIssue.categoryMismatch));
    expect(validateTransactionPayload(transaction(), []),
        contains(FinanceIssue.categoryCatalogUnavailable));
  });

  test('dates are real calendar dates and notes obey the code point limit', () {
    for (final date in [
      '2026-02-29',
      '2026-13-01',
      'bad',
      '2026-01-01T00:00:00'
    ]) {
      expect(validateTransactionPayload(transaction(date: date), categories),
          contains(FinanceIssue.date));
    }
    expect(
        validateTransactionPayload(transaction(date: '2024-02-29'), categories),
        isEmpty);
    expect(validateTransactionPayload(transaction(note: 'س' * 500), categories),
        isEmpty);
    expect(validateTransactionPayload(transaction(note: 'س' * 501), categories),
        contains(FinanceIssue.noteTooLong));
  });

  test('budgets allow general or expense categories and valid periods', () {
    final budget = <String, Object?>{
      'amount': '10.00',
      'month': 12,
      'year': 2026,
      'category_id': null
    };
    expect(validateBudgetPayload(budget, categories), isEmpty);
    expect(validateBudgetPayload({...budget, 'category_id': 2}, categories),
        isEmpty);
    expect(validateBudgetPayload({...budget, 'category_id': 1}, categories),
        contains(FinanceIssue.categoryMismatch));
    expect(validateBudgetPayload({...budget, 'category_id': 99}, categories),
        contains(FinanceIssue.category));
    expect(validateBudgetPayload({...budget, 'month': 13}, categories),
        contains(FinanceIssue.period));
    expect(validateBudgetPayload({...budget, 'year': 2019}, categories),
        contains(FinanceIssue.period));
  });

  test('422 messages use local translations without echoing response input',
      () {
    final request = RequestOptions(path: '/transactions');
    final error = DioException(
        requestOptions: request,
        response: Response(requestOptions: request, statusCode: 422, data: {
          'detail': [
            {
              'loc': ['body', 'note'],
              'type': 'string_too_long',
              'input': 'private-value'
            }
          ]
        }));
    expect(apiFailureMessage(error), FinanceIssue.noteTooLong.arabic);
    expect(apiFailureMessage(error), isNot(contains('private-value')));
    expect(
        validationIssueFromResponse(
            {'detail': 'Invalid category for transaction type'}),
        FinanceIssue.categoryRejected);
    expect(validationIssueFromResponse({'detail': 'private-value'}),
        FinanceIssue.other);
    expect(
        validationIssueFromResponse({'detail': 'ignored'},
            code: 'category_type_mismatch'),
        FinanceIssue.categoryMismatch);
    expect(
        validationIssueFromResponse({'detail': 'ignored'},
            code: 'category_unavailable'),
        FinanceIssue.category);
    expect(
        validationIssueFromResponse({
          'detail': [
            {
              'loc': ['body', 'transaction_date'],
              'type': 'date_parsing'
            }
          ]
        }),
        FinanceIssue.date);
  });
}

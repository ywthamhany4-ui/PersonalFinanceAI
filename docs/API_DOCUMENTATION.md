# API

Base prefix: `/api/v1`

Public:
- `GET /health`

Protected (require `Authorization: Bearer <Firebase ID token>`):
- `GET /dashboard`
- `GET /categories`
- `GET|POST /transactions`
- `GET|PATCH|DELETE /transactions/{id}`
- `GET|POST /budgets`
- `PATCH /budgets/{id}`
- `GET /analytics/monthly`
- `GET /analytics/categories`

Interactive OpenAPI documentation is available at `/docs` when the backend is running.

## Transactions

- `GET /api/v1/transactions?limit=50&offset=0` returns the authenticated user's transactions (`limit` 1–100; optional `start_date`, `end_date`, and `type=income|expense`). Each item contains `id`, `amount`, `type`, `category_id`, `note`, `transaction_date`, and `created_at`.
- `POST /api/v1/transactions` accepts `{ "amount": 125.50, "type": "expense", "category_id": 1, "note": "Lunch", "transaction_date": "2026-12-23" }` and returns the created transaction with HTTP 201. `note` can be null. The backend assigns `user_id` from the verified Firebase identity and validates that the category is shared or belongs to that user and matches the transaction type.
- `GET /api/v1/categories` returns shared categories and categories belonging to the authenticated user. Apply migration `0002_system_categories` to seed shared Arabic categories.
- `GET /api/v1/transactions/{id}`, `PATCH /api/v1/transactions/{id}`, and `DELETE /api/v1/transactions/{id}` only address records owned by the authenticated user; another user's ID returns 404.

## Analytics

- `GET /api/v1/analytics/report?month=12&year=2026` returns selected-month EGP income, expenses, net balance, comparison with the preceding calendar month, a six-month trend ending at the selected month, expense category totals, and the top five expense categories. Calendar ranges are start-inclusive and next-month-start-exclusive.
- `GET /api/v1/analytics/monthly?year=2026` returns monthly income, expenses, and net totals for the authenticated user.
- `GET /api/v1/analytics/categories?month=12&year=2026` returns expense totals grouped by category for the requested month. Omitting both filters retains the all-time category summary; provide both filters together.

## Budgets

- `GET /api/v1/budgets` lists the authenticated user's budgets with `amount`, `month`, `year`, nullable `category_id`, actual expense `spent`, `remaining`, and `usage_percent`.
- `POST /api/v1/budgets` creates a monthly budget with `{ "amount": 1000, "month": 12, "year": 2026, "category_id": null }`. Set `category_id` to an available expense category for a category budget. One general and one per-category budget are allowed per user/month.
- `PATCH /api/v1/budgets/{id}` updates the same fields; `DELETE /api/v1/budgets/{id}` deletes it. All routes scope records to the verified user. Migration `0003_category_budgets` adds category support and the partial unique indexes.

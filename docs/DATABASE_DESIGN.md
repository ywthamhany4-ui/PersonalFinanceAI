# Database Design

## users
Local application profile. `firebase_uid` is nullable and reserved for the Firebase identity mapping.

## categories
System categories have `user_id = NULL`; custom categories belong to a user.

## transactions
Every transaction belongs to one user and one category. Amounts use `NUMERIC(12,2)` and must be positive. `type` is `income` or `expense`.

## budgets
One budget per user/month/year. Amounts use `NUMERIC(12,2)`.

All private queries must be scoped using the authenticated user resolved by the backend. Client-supplied user IDs must never determine ownership.

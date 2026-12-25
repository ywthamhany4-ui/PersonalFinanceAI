# Pending operation validation

The sync banner's **مراجعة العمليات المعلقة** button reads the current user's
pending outbox and checks its payload against local rules and the cached category
catalog. It displays operation types and issue labels only. It does not send,
edit, delete, or acknowledge operations. A locally valid result does not establish
server acceptance or confirm that an earlier request did not commit. A missing or
stale catalog can make category checks inconclusive.

## Repair planning

1. Preserve the original outbox entry, operation identity and idempotency key.
2. Match prior request correlation IDs with sanitized server validation locations
   and check the server's recorded outcome for the original operation under an
   independently approved, read-only review.
3. If the server already committed, reconcile against the existing record through
   a separately approved workflow. Do not create another record.
4. If the server demonstrably did not commit, review the invalid fields with the
   user. A future, explicitly approved repair can correct the payload while
   retaining the original operation identity and key. A changed payload with an
   already-used key can produce a conflict, so establish the outcome first.

No repair, replay or outbox migration is implemented by this feature.

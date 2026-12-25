"""Add idempotency keys for offline create retries."""
from alembic import op
import sqlalchemy as sa

revision = "0004_offline_sync"
down_revision = "0003_category_budgets"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column("transactions", sa.Column("idempotency_key", sa.String(64), nullable=True))
    op.add_column("budgets", sa.Column("idempotency_key", sa.String(64), nullable=True))
    op.create_index(
        "ix_transactions_user_idempotency_key", "transactions",
        ["user_id", "idempotency_key"], unique=True,
        postgresql_where=sa.text("idempotency_key IS NOT NULL"),
    )
    op.create_index(
        "ix_budgets_user_idempotency_key", "budgets",
        ["user_id", "idempotency_key"], unique=True,
        postgresql_where=sa.text("idempotency_key IS NOT NULL"),
    )


def downgrade():
    op.drop_index("ix_budgets_user_idempotency_key", table_name="budgets")
    op.drop_index("ix_transactions_user_idempotency_key", table_name="transactions")
    op.drop_column("budgets", "idempotency_key")
    op.drop_column("transactions", "idempotency_key")

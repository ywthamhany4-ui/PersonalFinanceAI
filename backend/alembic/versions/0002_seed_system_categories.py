"""Seed shared categories required by the transaction form."""
from alembic import op
import sqlalchemy as sa

revision = "0002_system_categories"
down_revision = "0001_initial"
branch_labels = None
depends_on = None

CATEGORIES = (
    ("راتب", "income"), ("عمل حر", "income"), ("مكافأة", "income"), ("دخل آخر", "income"),
    ("طعام", "expense"), ("مواصلات", "expense"), ("سكن", "expense"), ("فواتير", "expense"),
    ("تعليم", "expense"), ("صحة", "expense"), ("ترفيه", "expense"), ("تسوق", "expense"), ("مصروفات أخرى", "expense"),
)


def upgrade():
    connection = op.get_bind()
    categories = sa.table("categories", sa.column("name", sa.String), sa.column("type", sa.String), sa.column("user_id", sa.Integer))
    for name, category_type in CATEGORIES:
        exists = sa.select(sa.literal(1)).select_from(categories).where(
            categories.c.user_id.is_(None), categories.c.name == name, categories.c.type == category_type
        ).exists()
        connection.execute(sa.insert(categories).from_select(
            ["name", "type", "user_id"], sa.select(sa.literal(name), sa.literal(category_type), sa.null()).where(~exists)
        ))


def downgrade():
    # Keep shared categories during downgrade because installations may have
    # pre-existing rows with these names and transactions may reference them.
    pass

"""Ensure the shared category catalog exists on upgraded databases.

This migration only inserts missing built-in categories. It never changes or
deletes user rows or existing shared categories.
"""
from alembic import op
import sqlalchemy as sa

revision = "0005_system_category_repair"
down_revision = "0004_offline_sync"
branch_labels = None
depends_on = None

CATEGORIES = (
    ("راتب", "income"),
    ("عمل حر", "income"),
    ("مكافأة", "income"),
    ("دخل آخر", "income"),
    ("طعام", "expense"),
    ("مواصلات", "expense"),
    ("سكن", "expense"),
    ("فواتير", "expense"),
    ("تعليم", "expense"),
    ("صحة", "expense"),
    ("ترفيه", "expense"),
    ("تسوق", "expense"),
    ("مصروفات أخرى", "expense"),
)


def upgrade():
    bind = op.get_bind()
    categories = sa.table(
        "categories",
        sa.column("user_id", sa.Integer),
        sa.column("name", sa.String(80)),
        sa.column("type", sa.String(10)),
    )
    for name, category_type in CATEGORIES:
        exists = sa.select(sa.literal(1)).select_from(categories).where(
                categories.c.user_id.is_(None),
                categories.c.name == name,
                categories.c.type == category_type,
            ).exists()
        bind.execute(
            sa.insert(categories).from_select(
                ["user_id", "name", "type"],
                sa.select(sa.null(), sa.literal(name), sa.literal(category_type)).where(~exists),
            )
        )


def downgrade():
    # Keep built-in rows: transactions can reference them and downgrade must
    # never delete user data or pre-existing categories.
    pass

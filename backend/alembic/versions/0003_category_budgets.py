"""Allow general and category-specific monthly budgets."""
from alembic import op
import sqlalchemy as sa

revision = "0003_category_budgets"
down_revision = "0002_system_categories"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column("budgets", sa.Column("category_id", sa.Integer(), nullable=True))
    op.create_index("ix_budgets_category_id", "budgets", ["category_id"])
    op.create_foreign_key(
        "fk_budgets_category_id_categories", "budgets", "categories",
        ["category_id"], ["id"], ondelete="CASCADE",
    )
    op.drop_constraint("uq_budget_user_month_year", "budgets", type_="unique")
    op.create_index(
        "uq_budget_user_month_year_general", "budgets",
        ["user_id", "month", "year"], unique=True,
        postgresql_where=sa.text("category_id IS NULL"),
    )
    op.create_index(
        "uq_budget_user_month_year_category", "budgets",
        ["user_id", "month", "year", "category_id"], unique=True,
        postgresql_where=sa.text("category_id IS NOT NULL"),
    )


def downgrade():
    op.drop_index("uq_budget_user_month_year_category", table_name="budgets")
    op.drop_index("uq_budget_user_month_year_general", table_name="budgets")
    op.create_unique_constraint("uq_budget_user_month_year", "budgets", ["user_id", "month", "year"])
    op.drop_constraint("fk_budgets_category_id_categories", "budgets", type_="foreignkey")
    op.drop_index("ix_budgets_category_id", table_name="budgets")
    op.drop_column("budgets", "category_id")

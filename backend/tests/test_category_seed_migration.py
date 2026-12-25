import importlib.util
from pathlib import Path
from unittest.mock import patch

from sqlalchemy import create_engine, text


def test_category_repair_migration_is_idempotent_and_preserves_existing_rows():
    migration_path = (
        Path(__file__).parents[1]
        / "alembic"
        / "versions"
        / "0005_reseed_system_categories.py"
    )
    spec = importlib.util.spec_from_file_location("category_repair", migration_path)
    migration = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(migration)

    engine = create_engine("sqlite://")
    with engine.begin() as connection:
        connection.execute(
            text(
                "CREATE TABLE categories (id INTEGER PRIMARY KEY, user_id INTEGER NULL, "
                "name VARCHAR(80) NOT NULL, type VARCHAR(10) NOT NULL)"
            )
        )
        connection.execute(
            text("INSERT INTO categories (user_id, name, type) VALUES (NULL, 'راتب', 'income')")
        )
        connection.execute(
            text("INSERT INTO categories (user_id, name, type) VALUES (77, 'خاص', 'expense')")
        )
        with patch.object(migration.op, "get_bind", return_value=connection):
            migration.upgrade()
            migration.upgrade()

        system = connection.execute(
            text("SELECT name, type FROM categories WHERE user_id IS NULL")
        ).all()
        private = connection.execute(
            text("SELECT name, type FROM categories WHERE user_id=77")
        ).all()
        assert len(system) == 13
        assert {row.type for row in system} == {"income", "expense"}
        assert private == [("خاص", "expense")]
    engine.dispose()

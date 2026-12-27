import psycopg
import pytest
from fastapi.testclient import TestClient

from taskboard.config import load_settings
from taskboard.main import app
from taskboard.migrate import migrate


@pytest.fixture(scope="session")
def conninfo() -> str:
    """Tests use a real Postgres, taken from the same DB_* variables as the app."""
    settings = load_settings()
    if not settings.db_name.endswith("_test"):
        pytest.exit("refusing to run: DB_NAME must end in _test, because tests drop tables")
    with psycopg.connect(settings.conninfo) as conn:
        conn.execute("DROP TABLE IF EXISTS tasks, schema_migrations")
    return settings.conninfo


@pytest.fixture
def client(conninfo):
    migrate(conninfo)
    with psycopg.connect(conninfo) as conn:
        conn.execute("TRUNCATE tasks RESTART IDENTITY")
    with TestClient(app) as test_client:
        yield test_client

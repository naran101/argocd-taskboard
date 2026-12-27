"""Apply SQL migrations in filename order.

Runs as an Argo CD Sync hook before the API rolls out. It is safe to run on every
sync: applied files are recorded, and an advisory lock stops two runs overlapping.
"""

import logging
import sys
import time
from pathlib import Path

import psycopg

from .config import load_settings

MIGRATIONS_DIR = Path(__file__).parent / "migrations"
LOCK_ID = 727_001
log = logging.getLogger("taskboard.migrate")


def migrate(conninfo: str) -> list[str]:
    """Apply pending migrations in one transaction and return their names."""
    applied_now = []
    with psycopg.connect(conninfo) as conn:
        conn.execute("SELECT pg_advisory_xact_lock(%s)", (LOCK_ID,))
        conn.execute(
            "CREATE TABLE IF NOT EXISTS schema_migrations ("
            " name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())"
        )
        done = {row[0] for row in conn.execute("SELECT name FROM schema_migrations")}
        for path in sorted(MIGRATIONS_DIR.glob("*.sql")):
            if path.name in done:
                continue
            conn.execute(path.read_bytes())
            conn.execute("INSERT INTO schema_migrations (name) VALUES (%s)", (path.name,))
            applied_now.append(path.name)
    return applied_now


def main(attempts: int = 10, delay: float = 3.0) -> int:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    settings = load_settings()
    for attempt in range(1, attempts + 1):
        try:
            applied = migrate(settings.conninfo)
        except psycopg.OperationalError as exc:
            # The database may still be starting. Bad SQL is a different error and fails at once.
            log.warning("database not ready (attempt %d/%d): %s", attempt, attempts, exc)
            if attempt < attempts:
                time.sleep(delay)
        else:
            log.info("applied: %s", ", ".join(applied) or "nothing, already up to date")
            return 0
    log.error("giving up: database unreachable")
    return 1


if __name__ == "__main__":
    sys.exit(main())

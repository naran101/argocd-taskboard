"""Settings come from environment variables only, so one image runs in every environment."""

import os
from dataclasses import dataclass, field

from psycopg.conninfo import make_conninfo


@dataclass(frozen=True)
class Settings:
    db_host: str
    db_port: str
    db_name: str
    db_user: str
    db_password: str = field(repr=False)
    environment: str
    version: str

    @property
    def conninfo(self) -> str:
        return make_conninfo(
            host=self.db_host,
            port=self.db_port,
            dbname=self.db_name,
            user=self.db_user,
            password=self.db_password,
            connect_timeout=5,
            application_name="taskboard",
        )


def load_settings() -> Settings:
    return Settings(
        db_host=os.environ.get("DB_HOST", "localhost"),
        db_port=os.environ.get("DB_PORT", "5432"),
        db_name=os.environ.get("DB_NAME", "taskboard"),
        db_user=os.environ.get("DB_USER", "taskboard"),
        db_password=os.environ.get("DB_PASSWORD", ""),
        environment=os.environ.get("APP_ENV", "local"),
        version=os.environ.get("APP_VERSION", "dev"),
    )

"""Task API: CRUD on tasks, plus the health and metrics endpoints Kubernetes needs."""

import time
from collections.abc import Iterator
from contextlib import asynccontextmanager
from datetime import datetime
from enum import StrEnum
from typing import Annotated

import psycopg
from fastapi import Depends, FastAPI, HTTPException, Request, Response
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest
from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool, PoolTimeout
from pydantic import BaseModel, StringConstraints

from .config import load_settings

REQUESTS = Counter("taskboard_http_requests_total", "HTTP requests", ["method", "route", "status"])
LATENCY = Histogram(
    "taskboard_http_request_duration_seconds", "HTTP request latency", ["method", "route"]
)
COLUMNS = "id, title, status, created_at, updated_at"


class Status(StrEnum):
    todo = "todo"
    doing = "doing"
    done = "done"


Title = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=200)]


class TaskCreate(BaseModel):
    title: Title


class TaskUpdate(BaseModel):
    title: Title | None = None
    status: Status | None = None


class Task(BaseModel):
    id: int
    title: str
    status: Status
    created_at: datetime
    updated_at: datetime


@asynccontextmanager
async def lifespan(app: FastAPI):
    settings = load_settings()
    # open=True returns immediately; the pool keeps retrying in the background. The process
    # therefore starts without a database, and /readyz reports whether it is usable.
    pool = ConnectionPool(
        settings.conninfo,
        min_size=1,
        max_size=5,
        timeout=3,
        open=True,
        check=ConnectionPool.check_connection,
        kwargs={"row_factory": dict_row},
    )
    app.state.settings = settings
    app.state.pool = pool
    yield
    pool.close()


app = FastAPI(title="Taskboard API", lifespan=lifespan)


@app.middleware("http")
async def record_metrics(request: Request, call_next):
    start = time.perf_counter()
    status = 500
    try:
        response = await call_next(request)
        status = response.status_code
        return response
    finally:
        # Label by route template, not raw path, so task IDs cannot explode cardinality.
        route = getattr(request.scope.get("route"), "path", "unmatched")
        REQUESTS.labels(request.method, route, status).inc()
        LATENCY.labels(request.method, route).observe(time.perf_counter() - start)


@app.exception_handler(PoolTimeout)
@app.exception_handler(psycopg.OperationalError)
async def database_unavailable(request: Request, exc: Exception) -> Response:
    return Response('{"detail":"database unavailable"}', 503, media_type="application/json")


def get_conn(request: Request) -> Iterator[psycopg.Connection]:
    with request.app.state.pool.connection() as conn:
        yield conn


Conn = Annotated[psycopg.Connection, Depends(get_conn, scope="function")]


@app.get("/healthz", include_in_schema=False)
def healthz() -> dict:
    """Liveness. Deliberately ignores the database: restarting this pod cannot fix Postgres."""
    return {"status": "ok"}


@app.get("/readyz", include_in_schema=False)
def readyz(conn: Conn) -> dict:
    """Readiness. Needs the database and its schema, so traffic only goes to usable pods."""
    if conn.execute("SELECT to_regclass('tasks') AS t").fetchone()["t"] is None:
        raise HTTPException(503, "schema not migrated")
    return {"status": "ready"}


@app.get("/metrics", include_in_schema=False)
def metrics() -> Response:
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)


@app.get("/api/info")
def info(request: Request) -> dict:
    settings = request.app.state.settings
    return {"environment": settings.environment, "version": settings.version}


@app.get("/api/tasks")
def list_tasks(conn: Conn, status: Status | None = None) -> list[Task]:
    if status is None:
        return conn.execute(f"SELECT {COLUMNS} FROM tasks ORDER BY id").fetchall()  # noqa: S608
    return conn.execute(
        f"SELECT {COLUMNS} FROM tasks WHERE status = %s ORDER BY id",  # noqa: S608
        (status.value,),
    ).fetchall()


@app.post("/api/tasks", status_code=201)
def create_task(body: TaskCreate, conn: Conn) -> Task:
    return conn.execute(
        f"INSERT INTO tasks (title) VALUES (%s) RETURNING {COLUMNS}",  # noqa: S608
        (body.title,),
    ).fetchone()


@app.patch("/api/tasks/{task_id}")
def update_task(task_id: int, body: TaskUpdate, conn: Conn) -> Task:
    task = conn.execute(
        "UPDATE tasks SET title = COALESCE(%s, title), status = COALESCE(%s, status),"  # noqa: S608
        f" updated_at = now() WHERE id = %s RETURNING {COLUMNS}",
        (body.title, body.status.value if body.status else None, task_id),
    ).fetchone()
    if task is None:
        raise HTTPException(404, "task not found")
    return task


@app.delete("/api/tasks/{task_id}", status_code=204)
def delete_task(task_id: int, conn: Conn) -> None:
    if conn.execute("DELETE FROM tasks WHERE id = %s", (task_id,)).rowcount == 0:
        raise HTTPException(404, "task not found")

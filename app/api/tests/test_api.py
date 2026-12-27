import psycopg
import pytest
from fastapi.testclient import TestClient

from taskboard.main import app
from taskboard.migrate import main as migrate_main
from taskboard.migrate import migrate


def test_task_lifecycle(client):
    created = client.post("/api/tasks", json={"title": "  Learn sync waves  "})
    assert created.status_code == 201
    task = created.json()
    assert (task["title"], task["status"]) == ("Learn sync waves", "todo")

    moved = client.patch(f"/api/tasks/{task['id']}", json={"status": "doing"}).json()
    assert (moved["title"], moved["status"]) == ("Learn sync waves", "doing")
    assert moved["updated_at"] > task["updated_at"]

    assert [t["id"] for t in client.get("/api/tasks?status=doing").json()] == [task["id"]]
    assert client.get("/api/tasks?status=done").json() == []

    assert client.delete(f"/api/tasks/{task['id']}").status_code == 204
    assert client.get("/api/tasks").json() == []


@pytest.mark.parametrize("title", ["", "   ", "x" * 201])
def test_rejects_bad_titles(client, title):
    assert client.post("/api/tasks", json={"title": title}).status_code == 422


def test_rejects_unknown_status(client):
    task = client.post("/api/tasks", json={"title": "t"}).json()
    assert client.patch(f"/api/tasks/{task['id']}", json={"status": "nope"}).status_code == 422


def test_missing_task_is_404(client):
    assert client.patch("/api/tasks/999", json={"status": "done"}).status_code == 404
    assert client.delete("/api/tasks/999").status_code == 404


def test_title_is_stored_as_data_not_sql(client):
    title = "'); DROP TABLE tasks; --"
    assert client.post("/api/tasks", json={"title": title}).json()["title"] == title
    assert len(client.get("/api/tasks").json()) == 1


def test_info_reports_environment_and_version(client):
    assert client.get("/api/info").json() == {"environment": "local", "version": "dev"}


def test_metrics_use_route_templates(client):
    client.patch("/api/tasks/424242", json={"status": "done"})
    body = client.get("/metrics").text
    assert 'route="/api/tasks/{task_id}",status="404"' in body
    assert "424242" not in body


def test_migrations_are_idempotent(client, conninfo):
    assert migrate(conninfo) == []


def test_not_ready_until_migrated(client, conninfo):
    assert client.get("/readyz").status_code == 200
    with psycopg.connect(conninfo) as conn:
        conn.execute("DROP TABLE tasks, schema_migrations")
    response = client.get("/readyz")
    assert (response.status_code, response.json()["detail"]) == (503, "schema not migrated")


def test_database_down_fails_readiness_but_not_liveness(monkeypatch):
    monkeypatch.setenv("DB_PORT", "1")
    with TestClient(app) as broken:
        assert broken.get("/healthz").status_code == 200
        assert broken.get("/readyz").status_code == 503
        assert broken.get("/api/tasks").status_code == 503


def test_migrate_gives_up_when_database_is_down(monkeypatch):
    monkeypatch.setenv("DB_PORT", "1")
    assert migrate_main(attempts=2, delay=0) == 1

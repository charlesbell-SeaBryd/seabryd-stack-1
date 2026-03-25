"""Tests for dc1-portal FastAPI app."""
import sys
sys.path.insert(0, '/opt/dc1-portal')

import pytest
from fastapi.testclient import TestClient


@pytest.fixture
def client(monkeypatch, tmp_path):
    """TestClient with isolated test manifest and env."""
    import os

    test_env = tmp_path / "portal.env"
    test_env.write_text(
        "PORTAL_PASSWORD=testpass\nSESSION_SECRET=testsecret12345678901234567890123456\n"
    )
    monkeypatch.setenv("PORTAL_ENV_PATH", str(test_env))
    monkeypatch.setenv("TEMPLATES_DIR", "/opt/dc1-portal/templates")
    monkeypatch.setenv("STATIC_DIR", "/opt/dc1-portal/static")

    test_manifest = tmp_path / "services.yaml"
    test_manifest.write_text("""
services:
  - id: test-svc
    name: "Test Service"
    domain: system
    unit: test.service
    port: 9999
    url: "http://dc1:9999"
    description: "test"
    enabled_at_boot: false
  - id: docker-svc
    name: "Docker Service"
    domain: system
    unit: null
    port: 8888
    url: "http://dc1:8888"
    description: "docker managed"
    enabled_at_boot: true
  - id: no-url-svc
    name: "No URL Service"
    domain: system
    unit: no-url.service
    port: 2049
    url: null
    description: "no web ui"
    enabled_at_boot: true
""")
    monkeypatch.setenv("MANIFEST_PATH", str(test_manifest))

    # Force reimport to pick up new env vars
    import importlib
    if 'manifest' in sys.modules:
        importlib.reload(sys.modules['manifest'])
    if 'main' in sys.modules:
        importlib.reload(sys.modules['main'])

    from main import app
    with TestClient(app, follow_redirects=False) as client:
        yield client


def test_root_redirects_to_login_when_unauthenticated(client):
    resp = client.get("/")
    assert resp.status_code in (302, 307)
    assert "/login" in resp.headers["location"]


def test_login_page_renders(client):
    resp = client.get("/login")
    assert resp.status_code == 200
    assert b"login" in resp.content.lower()


def test_login_with_wrong_password_fails(client):
    resp = client.post("/login", data={"password": "wrongpass"})
    assert resp.status_code in (200, 401)
    assert resp.headers.get("location", "") not in ("/", "http://testserver/")


def test_login_with_correct_password_succeeds(client):
    resp = client.post("/login", data={"password": "testpass"})
    assert resp.status_code in (302, 307)
    assert resp.headers["location"] in ("/", "http://testserver/")


def test_dashboard_accessible_after_login(client):
    login_resp = client.post("/login", data={"password": "testpass"})
    cookies = login_resp.cookies
    resp = client.get("/", cookies=cookies)
    assert resp.status_code == 200
    assert b"Test Service" in resp.content


def test_logout_clears_session(client):
    login_resp = client.post("/login", data={"password": "testpass"})
    cookies = login_resp.cookies
    logout_resp = client.post("/logout", cookies=cookies)
    assert logout_resp.status_code in (302, 307)
    resp = client.get("/", cookies=logout_resp.cookies)
    assert resp.status_code in (302, 307)


def test_api_status_accessible_without_auth(client):
    resp = client.get("/api/status")
    assert resp.status_code == 200
    data = resp.json()
    assert "services" in data
    assert any(s["id"] == "test-svc" for s in data["services"])


def test_api_start_requires_auth(client):
    resp = client.post("/api/service/test-svc/start")
    assert resp.status_code == 401


def test_api_start_returns_404_for_null_unit(client):
    login_resp = client.post("/login", data={"password": "testpass"})
    cookies = login_resp.cookies
    resp = client.post("/api/service/docker-svc/start", cookies=cookies)
    assert resp.status_code == 404


def test_api_logs_returns_404_for_null_unit(client):
    login_resp = client.post("/login", data={"password": "testpass"})
    cookies = login_resp.cookies
    resp = client.get("/api/service/docker-svc/logs", cookies=cookies)
    assert resp.status_code == 404


def test_api_start_returns_404_for_unknown_service(client):
    login_resp = client.post("/login", data={"password": "testpass"})
    cookies = login_resp.cookies
    resp = client.post("/api/service/does-not-exist/start", cookies=cookies)
    assert resp.status_code == 404


# ── Panel auth tests ───────────────────────────────────────────────────

def test_panel_gpu_requires_auth(client):
    resp = client.get("/api/panel/gpu")
    assert resp.status_code == 401


def test_panel_gpu_returns_gpu_list(client, monkeypatch):
    import asyncio

    async def fake_exec(*args, **kwargs):
        class FakeProc:
            async def communicate(self):
                output = b"Tesla V100-PCIE-16GB, 45, 80.00 W, 250.00 W, 30, 4096, 16160\n"
                return output, b""
            returncode = 0
        return FakeProc()

    monkeypatch.setattr(asyncio, "create_subprocess_exec", fake_exec)
    login = client.post("/login", data={"password": "testpass"})
    resp = client.get("/api/panel/gpu", cookies=login.cookies)
    assert resp.status_code == 200
    data = resp.json()
    assert "gpus" in data
    assert data["gpus"][0]["name"] == "Tesla V100-PCIE-16GB"
    assert data["gpus"][0]["temp_c"] == 45
    assert data["gpus"][0]["vram_total_mb"] == 16160


def test_panel_litellm_models_requires_auth(client):
    resp = client.get("/api/panel/litellm-models")
    assert resp.status_code == 401


def test_panel_litellm_models_returns_model_list(client, tmp_path, monkeypatch):
    litellm_cfg = tmp_path / "litellm_config.yaml"
    litellm_cfg.write_text(
        "model_list:\n"
        "  - model_name: \"local-coder [Qwen3-Coder]\"\n"
        "    litellm_params:\n"
        "      model: openai/local-coder\n"
    )
    import main as main_mod
    monkeypatch.setattr(main_mod, "LITELLM_CONFIG_PATH", litellm_cfg)
    login = client.post("/login", data={"password": "testpass"})
    resp = client.get("/api/panel/litellm-models", cookies=login.cookies)
    assert resp.status_code == 200
    data = resp.json()
    assert "models" in data
    assert "local-coder [Qwen3-Coder]" in data["models"]


def test_panel_disk_requires_auth(client):
    resp = client.get("/api/panel/disk")
    assert resp.status_code == 401


def test_panel_disk_returns_mount_list(client, monkeypatch):
    import asyncio

    async def fake_exec(*args, **kwargs):
        class FakeProc:
            async def communicate(self):
                out = (
                    b"Filesystem      Size  Used Avail Use% Mounted on\n"
                    b"/dev/sda1       1.8T  900G  900G  50% /home\n"
                    b"/dev/sdb1       3.6T  1.8T  1.8T  50% /models\n"
                )
                return out, b""
            returncode = 0
        return FakeProc()

    monkeypatch.setattr(asyncio, "create_subprocess_exec", fake_exec)
    login = client.post("/login", data={"password": "testpass"})
    resp = client.get("/api/panel/disk", cookies=login.cookies)
    assert resp.status_code == 200
    data = resp.json()
    assert "mounts" in data
    assert any(m["mount"] == "/home" for m in data["mounts"])
    assert any(m["mount"] == "/models" for m in data["mounts"])
    home = next(m for m in data["mounts"] if m["mount"] == "/home")
    assert home["use_pct"] == "50%"
    assert home["avail"] == "900G"


def test_panel_drives_requires_auth(client):
    resp = client.get("/api/panel/drives")
    assert resp.status_code == 401


def test_panel_drives_returns_health(client, monkeypatch):
    import asyncio, pathlib

    async def fake_exec(*args, **kwargs):
        class FakeProc:
            async def communicate(self):
                return b"SMART overall-health self-assessment test result: PASSED\n", b""
            returncode = 0
        return FakeProc()

    monkeypatch.setattr(asyncio, "create_subprocess_exec", fake_exec)
    # Make /dev/sda appear to exist
    monkeypatch.setattr(pathlib.Path, "exists", lambda self: str(self) == "/dev/sda")
    login = client.post("/login", data={"password": "testpass"})
    resp = client.get("/api/panel/drives", cookies=login.cookies)
    assert resp.status_code == 200
    data = resp.json()
    assert "drives" in data
    assert data["drives"][0]["device"] == "/dev/sda"
    assert data["drives"][0]["health"] == "PASSED"
    assert len(data["drives"]) == 1


def test_panel_nfs_samba_requires_auth(client):
    resp = client.get("/api/panel/nfs-samba")
    assert resp.status_code == 401


def test_panel_nfs_samba_returns_structure(client, monkeypatch):
    import asyncio

    call_count = 0
    async def fake_exec(*args, **kwargs):
        nonlocal call_count
        call_count += 1
        class FakeProc:
            async def communicate(self):
                if call_count == 1:  # showmount
                    return b"Export list for localhost:\n/srv/nfs 192.168.1.0/24\n", b""
                else:  # smbstatus
                    return b"Service      pid     Machine       Connected at\n---\ndata  1234  client  Mon Mar 24\n", b""
            returncode = 0
        return FakeProc()

    monkeypatch.setattr(asyncio, "create_subprocess_exec", fake_exec)
    login = client.post("/login", data={"password": "testpass"})
    resp = client.get("/api/panel/nfs-samba", cookies=login.cookies)
    assert resp.status_code == 200
    data = resp.json()
    assert "nfs_exports" in data
    assert "samba_shares" in data
    assert "/srv/nfs 192.168.1.0/24" in data["nfs_exports"]
    assert any("data" in s for s in data["samba_shares"])


def test_panel_system_requires_auth(client):
    resp = client.get("/api/panel/system")
    assert resp.status_code == 401


def test_panel_system_returns_resource_data(client, monkeypatch):
    import main as main_mod
    import psutil as ps

    monkeypatch.setattr(ps, "cpu_percent", lambda interval=None: 15.5)
    monkeypatch.setattr(ps, "virtual_memory", lambda: type("M", (), {
        "used": 48 * 1024**3, "total": 128 * 1024**3
    })())
    monkeypatch.setattr(ps, "getloadavg", lambda: (2.1, 1.8, 1.5))
    monkeypatch.setattr(ps, "boot_time", lambda: 0.0)
    import time
    monkeypatch.setattr(time, "time", lambda: 86400.0)  # 1 day uptime

    login = client.post("/login", data={"password": "testpass"})
    resp = client.get("/api/panel/system", cookies=login.cookies)
    assert resp.status_code == 200
    data = resp.json()
    assert "cpu_pct" in data
    assert "ram_used_gb" in data
    assert "load_1m" in data
    assert "uptime_human" in data
    assert data["cpu_pct"] == 15.5
    assert data["uptime_human"] == "1d 0h 0m"


def test_models_available_requires_auth(client):
    resp = client.get("/api/models/available")
    assert resp.status_code == 401


def test_models_available_returns_model_list(client, tmp_path, monkeypatch):
    import main as main_mod, pathlib

    hub = tmp_path / "hub"
    hub.mkdir()
    (hub / "ModelA.gguf").write_bytes(b"\x00" * (1024 * 1024 * 100))  # 100MB
    (hub / "ModelB.gguf").write_bytes(b"\x00" * (1024 * 1024 * 200))  # 200MB

    monkeypatch.setattr(main_mod, "MODELS_HUB", hub)
    monkeypatch.setattr(main_mod, "MODELS_SYMLINK_CODER",
                        hub / "ModelA.gguf")
    monkeypatch.setattr(main_mod, "MODELS_SYMLINK_REASONER",
                        hub / "ModelB.gguf")

    login = client.post("/login", data={"password": "testpass"})
    resp = client.get("/api/models/available", cookies=login.cookies)
    assert resp.status_code == 200
    data = resp.json()
    # Models should be list of objects with name and size_gb
    assert isinstance(data["models"], list)
    assert all("name" in m and "size_gb" in m for m in data["models"])
    names = {m["name"] for m in data["models"]}
    assert names == {"ModelA.gguf", "ModelB.gguf"}
    assert data["active"]["coder"] == "ModelA.gguf"
    assert data["active"]["reasoner"] == "ModelB.gguf"
    # Verify size is computed (100MB = 0.1 GB)
    model_a = next(m for m in data["models"] if m["name"] == "ModelA.gguf")
    assert model_a["size_gb"] == 0.1
    # Verify sort order
    model_names = [m["name"] for m in data["models"]]
    assert model_names == sorted(model_names)


def test_models_available_includes_subdirectory_models(client, tmp_path, monkeypatch):
    """Models in subdirectories should appear; multi-shard shows only first shard with total size."""
    import main as main_mod

    hub = tmp_path / "hub"
    hub.mkdir()
    (hub / "FlatModel.gguf").write_bytes(b"\x00" * (1024 * 1024 * 50))
    subdir = hub / "subdir"
    subdir.mkdir()
    (subdir / "ShardedModel-00001-of-00003.gguf").write_bytes(b"\x00" * (1024 * 1024 * 100))
    (subdir / "ShardedModel-00002-of-00003.gguf").write_bytes(b"\x00" * (1024 * 1024 * 100))
    (subdir / "ShardedModel-00003-of-00003.gguf").write_bytes(b"\x00" * (1024 * 1024 * 100))

    monkeypatch.setattr(main_mod, "MODELS_HUB", hub)
    monkeypatch.setattr(main_mod, "MODELS_SYMLINK_CODER", hub / "FlatModel.gguf")
    monkeypatch.setattr(main_mod, "MODELS_SYMLINK_REASONER", hub / "nonexistent.gguf")

    login = client.post("/login", data={"password": "testpass"})
    resp = client.get("/api/models/available", cookies=login.cookies)
    data = resp.json()
    names = {m["name"] for m in data["models"]}
    # Flat model and first shard (with subdir path) should appear
    assert "FlatModel.gguf" in names
    assert "subdir/ShardedModel-00001-of-00003.gguf" in names
    # Other shards should NOT appear
    assert "subdir/ShardedModel-00002-of-00003.gguf" not in names
    assert "subdir/ShardedModel-00003-of-00003.gguf" not in names
    # Total size of sharded model = 3 * 100MB = 0.3 GB
    sharded = next(m for m in data["models"] if "Sharded" in m["name"])
    assert sharded["size_gb"] == 0.3


def test_kopia_backup_now_requires_auth(client):
    resp = client.post("/api/kopia/backup-now")
    assert resp.status_code == 401


def test_kopia_backup_now_starts_service(client, monkeypatch):
    import asyncio

    async def fake_exec(*args, **kwargs):
        class FakeProc:
            async def communicate(self): return b"", b""
            returncode = 0
        return FakeProc()

    monkeypatch.setattr(asyncio, "create_subprocess_exec", fake_exec)
    login = client.post("/login", data={"password": "testpass"})
    resp = client.post("/api/kopia/backup-now", cookies=login.cookies)
    assert resp.status_code == 200
    assert resp.json()["status"] == "started"


def test_kopia_backup_now_returns_500_on_failure(client, monkeypatch):
    import asyncio

    async def fake_exec(*args, **kwargs):
        class FakeProc:
            async def communicate(self): return b"", b"Unit not found."
            returncode = 1
        return FakeProc()

    monkeypatch.setattr(asyncio, "create_subprocess_exec", fake_exec)
    login = client.post("/login", data={"password": "testpass"})
    resp = client.post("/api/kopia/backup-now", cookies=login.cookies)
    assert resp.status_code == 500
    assert "Unit not found" in resp.json()["detail"]


def test_switch_model_requires_auth(client):
    resp = client.post("/api/service/llm-coder/switch-model?model=test.gguf")
    assert resp.status_code == 401


def test_switch_model_404_for_non_llm_service(client):
    login = client.post("/login", data={"password": "testpass"})
    resp = client.post(
        "/api/service/test-svc/switch-model?model=test.gguf",
        cookies=login.cookies,
    )
    assert resp.status_code == 404


def test_switch_model_400_for_missing_model(client, monkeypatch):
    import main as main_mod, pathlib
    # Point MODELS_HUB to empty temp dir so model won't exist
    monkeypatch.setattr(main_mod, "MODELS_HUB", pathlib.Path("/tmp/nonexistent_hub"))
    login = client.post("/login", data={"password": "testpass"})
    resp = client.post(
        "/api/service/llm-coder/switch-model?model=NoSuchModel.gguf",
        cookies=login.cookies,
    )
    assert resp.status_code == 400


def test_kopia_last_backup_returns_est(tmp_path, monkeypatch):
    """_kopia_last_backup should convert UTC log timestamps to Eastern time."""
    import main as main_mod
    import pathlib

    log_dir = tmp_path / ".cache" / "kopia" / "cli-logs"
    log_dir.mkdir(parents=True)

    # Write a fake log with a known UTC timestamp
    # 2026-03-24T15:18:35Z UTC = 2026-03-24 11:18:35 EDT (DST active in March)
    log_file = log_dir / "20260324T151835Z-snapshot-create.0.log"
    log_file.write_text(
        "2026-03-24T15:18:35.287034Z INFO kopia/cli Created snapshot with root abc123\n"
    )

    monkeypatch.setattr(pathlib.Path, "home", lambda: tmp_path)

    result = main_mod._kopia_last_backup()
    assert result is not None
    assert "EDT" in result or "EST" in result
    assert "UTC" not in result
    # 15:18 UTC -> 11:18 EDT
    assert "11:18:35" in result

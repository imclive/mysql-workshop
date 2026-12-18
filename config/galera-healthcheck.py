#!/usr/bin/env python3
"""
Lightweight HTTP healthcheck sidecar for MariaDB Galera Cluster + HAProxy.
Listens on TCP 9200:
  - GET /health       -> 200 OK if node is Primary & Synced (safe for READ traffic)
  - GET /health/read  -> 200 OK if node is Primary & Synced (safe for READ traffic)
  - GET /health/write -> 200 OK if node is Primary, Synced, and read_only=OFF (safe for WRITE traffic)
Returns 503 Service Unavailable otherwise so HAProxy drains desynced/non-primary nodes immediately.
"""

import json
import os
import socket
import subprocess
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

LISTEN_HOST = os.environ.get("HC_HOST", "0.0.0.0")
LISTEN_PORT = int(os.environ.get("HC_PORT", "9200"))
DB_USER = os.environ.get("HC_DB_USER", "galera_hc")
DB_SOCKET = os.environ.get("HC_DB_SOCKET", "/var/lib/mysql/mysql.sock")
HOSTNAME = socket.gethostname()

SQL_QUERY = (
    "SELECT VARIABLE_NAME, VARIABLE_VALUE FROM information_schema.GLOBAL_STATUS "
    "WHERE UPPER(VARIABLE_NAME) IN ("
    "'WSREP_LOCAL_STATE','WSREP_LOCAL_STATE_COMMENT','WSREP_CLUSTER_STATUS',"
    "'WSREP_READY','WSREP_CONNECTED','WSREP_CLUSTER_SIZE'"
    ") "
    "UNION ALL "
    "SELECT 'read_only', CAST(@@global.read_only AS CHAR);"
)


def check_galera(require_writable: bool) -> tuple[bool, dict]:
    try:
        proc = subprocess.run(
            [
                "/usr/bin/mariadb",
                "--protocol=socket",
                f"--socket={DB_SOCKET}",
                f"--user={DB_USER}",
                "--batch",
                "--skip-column-names",
                "--connect-timeout=2",
                "-e",
                SQL_QUERY,
            ],
            capture_output=True,
            text=True,
            timeout=3,
            check=False,
        )
    except Exception as exc:
        return False, {"status": "error", "node": HOSTNAME, "error": str(exc)}

    if proc.returncode != 0:
        return False, {
            "status": "error",
            "node": HOSTNAME,
            "error": proc.stderr.strip() or f"mariadb exited {proc.returncode}",
        }

    metrics: dict[str, str] = {}
    for line in proc.stdout.splitlines():
        parts = line.split("\t", 1)
        if len(parts) == 2:
            metrics[parts[0].lower()] = parts[1].strip()

    is_synced = (
        metrics.get("wsrep_ready") == "ON"
        and metrics.get("wsrep_connected") == "ON"
        and metrics.get("wsrep_cluster_status") == "Primary"
        and metrics.get("wsrep_local_state") == "4"
    )
    is_writable = metrics.get("read_only", "1") in ("0", "OFF")
    healthy = is_synced and (is_writable if require_writable else True)

    payload = {
        "status": "healthy" if healthy else "unhealthy",
        "node": HOSTNAME,
        "mode": "write" if require_writable else "read",
        "wsrep_local_state": metrics.get("wsrep_local_state", ""),
        "wsrep_local_state_comment": metrics.get("wsrep_local_state_comment", ""),
        "wsrep_cluster_status": metrics.get("wsrep_cluster_status", ""),
        "wsrep_cluster_size": metrics.get("wsrep_cluster_size", "0"),
        "wsrep_ready": metrics.get("wsrep_ready", ""),
        "read_only": "OFF" if is_writable else "ON",
    }
    return healthy, payload


class HealthHandler(BaseHTTPRequestHandler):
    def _handle(self, send_body: bool) -> None:
        path = self.path.split("?", 1)[0].rstrip("/") or "/health"
        if path not in ("/health", "/health/read", "/health/write"):
            self.send_response(404)
            self.end_headers()
            return

        require_writable = path == "/health/write"
        healthy, payload = check_galera(require_writable=require_writable)
        body = (json.dumps(payload) + "\n").encode("utf-8")

        self.send_response(200 if healthy else 503)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if send_body:
            self.wfile.write(body)

    def do_GET(self) -> None:
        self._handle(send_body=True)

    def do_HEAD(self) -> None:
        self._handle(send_body=False)

    def log_message(self, fmt: str, *args) -> None:
        # Suppress per-poll access logs to avoid flooding journald
        return


if __name__ == "__main__":
    ThreadingHTTPServer.allow_reuse_address = True
    server = ThreadingHTTPServer((LISTEN_HOST, LISTEN_PORT), HealthHandler)
    server.serve_forever()

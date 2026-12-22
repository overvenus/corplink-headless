#!/usr/bin/env bash
# Exercise make and the real TCP relay on loopback without a Mac or a registry.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/container" <<'STUB'
#!/usr/bin/env bash
set -eu
case "$1 $2" in
    'builder start') exit 0 ;;
    'builder status')
        echo '[{"status":"running","networks":[{"network":"default","ipv4Gateway":"127.0.0.1","ipv4Address":"127.0.0.1/8"}]}]'
        ;;
    'build --build-arg')
        relay=${3#HTTP_PROXY=}
        test "$5" = "HTTPS_PROXY=$relay"
        test "$7" = "NO_PROXY=example.test"
        test "$HTTP_PROXY" = "$EXPECTED_PROXY"
        test "$HTTPS_PROXY" = "$EXPECTED_PROXY"
        test "$relay" != "$HTTP_PROXY"
        echo "$relay" > "$TEST_DIR/relay"
        curl --noproxy '*' -fsS --max-time 3 "$relay/probe" > "$TEST_DIR/result"
        exit "$BUILD_EXIT"
        ;;
    *) exit 1 ;;
esac
STUB
chmod +x "$tmp/container"
export PATH="$tmp:$PATH" TEST_DIR="$tmp"
python3 - <<'PY'
import functools
import http.server
import os
from pathlib import Path
import socket
import subprocess
import threading
import urllib.parse

tmp = Path(os.environ["TEST_DIR"])
(tmp / "probe").write_text("ok")
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(tmp))
with http.server.HTTPServer(("127.0.0.1", 0), handler) as server:
    port = server.server_port
    threading.Thread(target=server.serve_forever, daemon=True).start()
    for address, url, code in (
        (f"127.0.0.1:{port}", f"http://127.0.0.1:{port}", 0),
        (f"localhost:{port}", f"http://localhost:{port}", 0),
        (f"http://localhost:{port}", f"http://localhost:{port}", 1),
    ):
        cmd = ["make", "build", "RUNTIME=container", f"BUILD_PROXY={address}",
               "BUILD_NO_PROXY=example.test"]
        result = subprocess.run(
            cmd, timeout=15, capture_output=True, text=True,
            env=dict(os.environ, BUILD_EXIT=str(code), EXPECTED_PROXY=url),
        )
        assert (result.returncode == 0) == (code == 0), result.stderr
        assert (tmp / "result").read_text() == "ok", result.stderr
        (tmp / "result").unlink()
        relay = urllib.parse.urlsplit((tmp / "relay").read_text().strip())
        with socket.socket() as client:
            assert client.connect_ex((relay.hostname, relay.port)) != 0
    server.shutdown()

for invalid in (str(port), "localhost", "host:0", "host:65536", "host:bad",
                f"socks5://localhost:{port}", f"localhost:{port}/path", f"user@localhost:{port}"):
    result = subprocess.run(
        ["make", "build", "RUNTIME=container", f"BUILD_PROXY={invalid}"],
        timeout=10, capture_output=True, text=True,
    )
    assert result.returncode and "BUILD_PROXY must be" in result.stderr, result.stderr
PY

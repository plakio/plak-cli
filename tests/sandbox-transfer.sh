#!/usr/bin/env bash
# CLI-59: link a local site to a sandbox and pull its export over HTTP.
set -euo pipefail
ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT_DIR"
./compile.sh >/dev/null
for f in main shared/sandbox-transfer shared/panel-migrate commands/sandbox commands/site/pull commands/site/push; do
    bash -n "$f"
done

tmpdir=$(mktemp -d)
server_pid=""
cleanup() {
    [ -n "$server_pid" ] && kill "$server_pid" 2>/dev/null || true
    rm -rf "$tmpdir"
}
trap cleanup EXIT

export PLAK_NO_PATH_PRELUDE=1
export HOME="$tmpdir/home"
export PLAK_HOME="$HOME/.plak"
export PLAK_SSH_CONFIG="$HOME/.ssh/config"
mkdir -p "$HOME/.ssh" "$HOME/Plak/Sites/myshop.localhost/public/wp-content"

uuid="a$(printf 'b%.0s' $(seq 1 31))"
printf '<?php\n' > "$HOME/Plak/Sites/myshop.localhost/public/wp-config.php"
printf '<?php\n' > "$HOME/Plak/Sites/myshop.localhost/public/wp-content/index.php"
printf 'production\n' > "$HOME/Plak/Sites/myshop.localhost/.remote"

# --- stub Sandbox API: one active site, one export, one download ---
cat > "$tmpdir/stub.py" <<'PY'
import http.server, io, json, os, sys, zipfile

PORT = int(sys.argv[1])
state = {"expired": False, "posts": 0, "polls": 0, "import_posts": 0, "import_polls": 0, "import_uploads": 0, "uploaded_bytes": 0, "uploaded_sha": ""}

buf = io.BytesIO()
with zipfile.ZipFile(buf, "w") as z:
    z.writestr("public_html/wp-config.php", "<?php\n")
    z.writestr("public_html/wp-content/index.php", "<?php\n")
    z.writestr("public_html/db_export.sql", "CREATE TABLE demo (id int);\n")
ZIP = buf.getvalue()

class H(http.server.BaseHTTPRequestHandler):
    def _json(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _site(self):
        return {
            "site": {
                "uuid": "a" + "b" * 31,
                "subdomain": "demo",
                "domain": "demo.sandbox.test",
                "url": "https://demo.sandbox.test",
                "public_url": "https://sandbox.test/s/" + "a" + "b" * 31,
                "status": "active",
                "expires_at": "2030-01-01T00:00:00+00:00",
                "created_at": "2026-01-01T00:00:00+00:00",
                "plugins": [],
                "duration_hours": 24,
            },
            "credentials": {
                "wordpress": {"username": "wp-user", "password": "wp-secret"},
                "database": {"host": "localhost", "name": "db", "username": "db-user", "password": "db-secret"},
            },
        }

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path == "/__stats":
            self._json(200, state)
            return
        if path == "/__expire":
            state["expired"] = True
            self._json(200, {"expired": True})
            return
        if path == "/download":
            self.send_response(200)
            self.send_header("Content-Type", "application/zip")
            self.send_header("Content-Length", str(len(ZIP)))
            self.end_headers()
            self.wfile.write(ZIP)
            return
        if path == "/api/v1/public/sites/" + "a" + "b" * 31:
            if state["expired"]:
                self._json(404, {"success": False, "code": "site.not_found", "error": "Site not found or no longer available."})
            else:
                self._json(200, self._site())
            return
        if path == "/api/v1/public/sites/" + "a" + "b" * 31 + "/transfers/trf_test":
            state["polls"] += 1
            if state["polls"] < 2:
                self._json(200, {"success": True, "transfer": {"id": "trf_test", "direction": "export", "status": "exporting"}})
            else:
                self._json(200, {"success": True, "transfer": {
                    "id": "trf_test", "direction": "export", "status": "ready",
                    "download_url": "http://127.0.0.1:%d/download" % PORT,
                    "sha256": __import__("hashlib").sha256(ZIP).hexdigest(),
                    "size_bytes": len(ZIP),
                }})
            return
        if path == "/api/v1/public/sites/" + "a" + "b" * 31 + "/transfers/trf_import":
            state["import_polls"] += 1
            status = "validating" if state["import_polls"] < 2 else "completed"
            self._json(200, {"success": True, "transfer": {"id": "trf_import", "direction": "import", "status": status}})
            return
        self._json(404, {"success": False, "code": "not_found", "error": "Not found."})

    def do_POST(self):
        path = self.path.split("?", 1)[0]
        if path == "/api/v1/public/sites/" + "a" + "b" * 31 + "/transfers":
            length = int(self.headers.get("Content-Length", "0") or "0")
            raw = self.rfile.read(length) or b"{}"
            try:
                body = json.loads(raw)
            except Exception:
                body = {}
            if body.get("direction") == "import":
                state["import_posts"] += 1
                self._json(202, {"success": True, "transfer": {
                    "id": "trf_import", "direction": "import", "status": "awaiting_upload",
                    "upload_url": "http://127.0.0.1:%d/upload/trf_import" % PORT,
                }})
                return
            state["posts"] += 1
            self._json(202, {"success": True, "transfer": {"id": "trf_test", "direction": "export", "status": "queued"}})
            return
        self._json(404, {"success": False, "code": "not_found", "error": "Not found."})

    def do_PUT(self):
        path = self.path.split("?", 1)[0]
        if path == "/upload/trf_import":
            length = int(self.headers.get("Content-Length", "0") or "0")
            body = self.rfile.read(length) if length > 0 else b""
            state["import_uploads"] += 1
            state["uploaded_bytes"] = len(body)
            state["uploaded_sha"] = __import__("hashlib").sha256(body).hexdigest()
            self._json(202, {"success": True, "transfer": {"id": "trf_import", "direction": "import", "status": "queued"}})
            return
        self._json(404, {"success": False, "code": "not_found", "error": "Not found."})

    def log_message(self, *args):
        pass

http.server.ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
PY

port=18996
python3 "$tmpdir/stub.py" "$port" &
server_pid=$!
for _ in $(seq 1 50); do
    curl -s -m 1 "http://127.0.0.1:$port/__stats" >/dev/null 2>&1 && break
    sleep 0.1
done
export PLAK_SANDBOX_URL="http://127.0.0.1:$port"
export PLAK_SANDBOX_TRANSFER_POLL=0.1
export PLAK_SANDBOX_TRANSFER_TIMEOUT=10

python3 - "$PLAK_HOME" "$uuid" "$PLAK_SANDBOX_URL" <<'PY'
import json, os, sys
home, uuid, base = sys.argv[1:4]
doc = {
    "version": 2,
    "sites": {
        uuid: {
            "uuid": uuid,
            "subdomain": "demo",
            "domain": "demo.sandbox.test",
            "url": "https://demo.sandbox.test",
            "public_url": "https://sandbox.test/s/" + uuid,
            "status": "active",
            "expires_at": "2030-01-01T00:00:00+00:00",
            "created_at": "2026-01-01T00:00:00+00:00",
            "origin": "cli",
            "via": "direct",
            "sandbox_url": base,
        }
    },
    "pending": {},
}
os.makedirs(home, exist_ok=True)
with open(os.path.join(home, "sandbox-sites.json"), "w", encoding="utf-8") as fh:
    json.dump(doc, fh)
os.chmod(os.path.join(home, "sandbox-sites.json"), 0o600)
PY

source ./plak.sh >/dev/null

fail() { echo "sandbox transfer test failed: $1" >&2; exit 1; }

gum() { printf '%s\n' "$*"; }
source_config() { :; }
export HTTP_PORT=80
export HTTPS_PORT=443
plak_wp_cli() {
    if [ "${1:-}" = "option" ] && [ "${2:-}" = "get" ]; then
        echo "https://myshop.localhost"
        return 0
    fi
    return 0
}
inject_mu_plugin() { :; }
regenerate_caddyfile() { :; }
export HELPER_LOG="$tmpdir/helper.log"
cat > "$tmpdir/helper-stub.sh" <<'HELPER'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$HELPER_LOG"
if [ "${1:-}" = "backup" ]; then
    name="backup-$$.zip"
    python3 - "$name" <<'PYZIP'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("wp-config.php", "<?php\n")
    z.writestr("wp-content/index.php", "<?php\n")
    z.writestr("db_export.sql", "CREATE TABLE demo (id int);\n")
PYZIP
    printf '%s\n' "$name"
    exit 0
fi
exit 0
HELPER
plak_fetch_go_runtime() { cp "$tmpdir/helper-stub.sh" "$1"; }

# --- link ---
link_json=$(./plak.sh sandbox link demo myshop --json) || fail "link"
printf '%s' "$link_json" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["linked"] and d["remote"] == "sandbox-demo", d' || fail "link json"
[ "$(cat "$HOME/Plak/Sites/myshop.localhost/.remote")" = "sandbox-demo" ] || fail "remote alias"
[ -f "$HOME/Plak/Sites/myshop.localhost/.sandbox-link" ] || fail "link file"
[ "$(stat -c '%a' "$HOME/Plak/Sites/myshop.localhost/.sandbox-link")" = "600" ] || fail "link mode"
if grep -q 'wp-secret\|db-secret' "$HOME/Plak/Sites/myshop.localhost/.sandbox-link"; then fail "link leaked credentials"; fi
./plak.sh sandbox links | grep -q 'myshop -> demo.sandbox.test (active' || fail "links output"

# A dormant panel link must not demand a panel connection while the sandbox is
# the active target.
python3 - "$HOME/Plak/Sites/myshop.localhost/.panel-link" <<'PY'
import json, sys
json.dump({"panel_url": "https://panel.example", "account": "a@example.test",
           "site": {"id": 7, "domain": "myshop.example"}, "remote": "production"},
          open(sys.argv[1], "w"))
PY
if ! plak_panel_revalidate_link myshop >/dev/null 2>&1; then fail "dormant panel link blocked"; fi
rm -f "$HOME/Plak/Sites/myshop.localhost/.panel-link"

# --- pull: POST export, poll, download, local migrate stub ---
( plak_site_pull myshop --yes ) >"$tmpdir/pull.out" 2>&1 || { cat "$tmpdir/pull.out"; fail "pull"; }
grep -q 'Sandbox pulled into myshop.localhost' "$tmpdir/pull.out" || { cat "$tmpdir/pull.out"; fail "pull output"; }
grep -q -- 'migrate --url=.*--source-home=https://demo.sandbox.test --source-siteurl=https://demo.sandbox.test --destination-home=https://myshop.localhost' "$HELPER_LOG" || { cat "$HELPER_LOG"; fail "migrate args"; }
stats=$(curl -s "http://127.0.0.1:$port/__stats")
printf '%s' "$stats" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["posts"] == 1 and d["polls"] >= 2, d' || fail "API calls"

# --- push: local backup, POST import, upload, completed ---
( plak_site_push myshop --yes ) >"$tmpdir/push.out" 2>&1 || { cat "$tmpdir/push.out"; fail "push"; }
grep -q 'Sandbox import completed' "$tmpdir/push.out" || { cat "$tmpdir/push.out"; fail "push output"; }
grep -q -- 'backup . --quiet --format=filename' "$HELPER_LOG" || { cat "$HELPER_LOG"; fail "backup call"; }
stats=$(curl -s "http://127.0.0.1:$port/__stats")
printf '%s' "$stats" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["import_posts"] == 1 and d["import_uploads"] == 1 and d["import_polls"] >= 2, d' || fail "import API calls"
printf '%s' "$stats" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["uploaded_bytes"] > 0 and len(d["uploaded_sha"]) == 64, d' || fail "upload body"
if find "$HOME/Plak/Sites/myshop.localhost/public" -maxdepth 1 -name 'backup-*.zip' | grep -q .; then fail "local backup left in site"; fi

# --- dormant link: production remote wins, sandbox link is kept ---
remote=$(plak_sandbox_link_remote myshop)
printf 'production\n' > "$HOME/Plak/Sites/myshop.localhost/.remote"
if plak_sandbox_link_active myshop; then fail "dormant link still active"; fi
./plak.sh sandbox links | grep -q 'myshop -> demo.sandbox.test (dormant' || fail "dormant listing"
printf '%s\n' "$remote" > "$HOME/Plak/Sites/myshop.localhost/.remote"

# --- expired sandbox stops before any transfer POST ---
curl -s "http://127.0.0.1:$port/__expire" >/dev/null
before=$(curl -s "http://127.0.0.1:$port/__stats" | python3 -c 'import json,sys; print(json.load(sys.stdin)["posts"])')
if ( plak_site_pull myshop --yes ) >"$tmpdir/expired.out" 2>&1; then fail "expired pull succeeded"; fi
grep -qi 'not found\|not active\|no longer' "$tmpdir/expired.out" || { cat "$tmpdir/expired.out"; fail "expired message"; }
after=$(curl -s "http://127.0.0.1:$port/__stats" | python3 -c 'import json,sys; print(json.load(sys.stdin)["posts"])')
[ "$before" = "$after" ] || fail "expired pull created a transfer"
before_import=$(curl -s "http://127.0.0.1:$port/__stats" | python3 -c 'import json,sys; print(json.load(sys.stdin)["import_posts"])')
if ( plak_site_push myshop --yes ) >"$tmpdir/expired-push.out" 2>&1; then fail "expired push succeeded"; fi
grep -qi 'not found\|not active\|no longer' "$tmpdir/expired-push.out" || { cat "$tmpdir/expired-push.out"; fail "expired push message"; }
after_import=$(curl -s "http://127.0.0.1:$port/__stats" | python3 -c 'import json,sys; print(json.load(sys.stdin)["import_posts"])')
[ "$before_import" = "$after_import" ] || fail "expired push created an import"

# --- unlink removes the active target ---
./plak.sh sandbox unlink myshop --json | python3 -c 'import json,sys; assert json.load(sys.stdin)["unlinked"]' || fail "unlink"
[ ! -f "$HOME/Plak/Sites/myshop.localhost/.sandbox-link" ] || fail "link remains"
[ ! -f "$HOME/Plak/Sites/myshop.localhost/.remote" ] || fail "active remote remains"

echo "sandbox transfer tests passed"

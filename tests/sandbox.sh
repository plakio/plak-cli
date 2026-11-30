#!/usr/bin/env bash
# plakio/plak-cli#78: plak sandbox create/list/show/import against a local stub.
set -euo pipefail
ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT_DIR"
./compile.sh >/dev/null
for f in main shared/service-http commands/sandbox; do bash -n "$f"; done

tmpdir=$(mktemp -d)
server_pid=""
cleanup() {
    [ -n "$server_pid" ] && kill "$server_pid" 2>/dev/null || true
    rm -rf "$tmpdir"
}
trap cleanup EXIT

export PLAK_NO_PATH_PRELUDE=1
export HOME="$tmpdir/home"
mkdir -p "$HOME"
export PLAK_HOME="$HOME/.plak"
source ./plak.sh >/dev/null

fail() { echo "sandbox test failed: $1" >&2; exit 1; }

cat > "$tmpdir/stub.py" <<'PY'
import datetime, http.server, json, urllib.parse

TOKENS = {
    "panel-test-token": {"sandboxes:read", "sandboxes:write"},
    "read-only-token": {"sandboxes:read"},
}
UUID_TO_SUB = {
    "a" * 32: "demo",
    "b" * 32: "imported",
    "d" * 32: "retry-demo",
    "e" * 32: "pending-demo",
    "1" * 32: "panel-demo",
    "2" * 32: "panel-retry",
    "9" * 32: "panel-only",
}
state = {
    "attempts": {},
    "keys": [],
    "requests": [],
    "panel_keys": {},
    "panel_requests": [],
    "panel_polls": 0,
    "imports": [],
    "next_id": 1,
    "sandboxes": {},
}
def now():
    return datetime.datetime.now(datetime.timezone.utc).isoformat()
def expires(hours=24):
    return (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=hours)).isoformat()
def site_for(sub, uuid, status="active", duration=24):
    return {
        "uuid": uuid,
        "subdomain": sub,
        "domain": sub + ".sandbox.test",
        "url": "https://" + sub + ".sandbox.test",
        "public_url": "https://sandbox.test/s/" + uuid,
        "status": status,
        "expires_at": expires(duration),
        "created_at": now(),
        "plugins": [],
        "duration_hours": duration,
    }
def panel_site(sid, sub, uuid, status="active", duration=24, created_via="panel"):
    rec = site_for(sub, uuid, status, duration)
    rec.update({
        "id": sid,
        "domain": sub + ".plak.cloud",
        "url": "https://" + sub + ".plak.cloud",
        "public_url": "https://sandbox.test/s/" + uuid,
        "plugins": ["devkit"],
        "created_via": created_via,
        "last_synced_at": now(),
        "error_code": None,
        "error_message": None,
    })
    return rec
state["sandboxes"][99] = panel_site(99, "panel-only", "9" * 32, duration=168)
def credentials():
    return {
        "wordpress": {"username": "admin-test", "password": "wp-secret"},
        "database": {"host": "db.test", "name": "dbname", "username": "dbuser", "password": "db-secret"},
    }

class H(http.server.BaseHTTPRequestHandler):
    def _json(self, code, obj, headers=None):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        self.end_headers()
        try:
            self.wfile.write(body)
        except BrokenPipeError:
            pass

    def _body(self):
        length = int(self.headers.get("Content-Length", 0))
        return json.loads(self.rfile.read(length) or b"{}")

    def _auth(self, scope):
        auth = self.headers.get("Authorization", "")
        token = auth[7:] if auth.startswith("Bearer ") else ""
        scopes = TOKENS.get(token)
        if scopes is None:
            self._json(401, {"code": "unauthenticated", "message": "Unauthenticated."})
            return False
        if scope not in scopes:
            self._json(403, {"code": "personal_token.forbidden", "message": "This token lacks the required scope.", "hint": "Create a key with the scope."})
            return False
        return True

    def _panel_list(self, url):
        query = urllib.parse.parse_qs(url.query)
        try:
            page = max(1, int(query.get("page", ["1"])[0]))
            per_page = max(1, min(100, int(query.get("per_page", ["25"])[0])))
        except ValueError:
            page, per_page = 1, 25
        items = list(state["sandboxes"].values())
        status = query.get("status", [""])[0]
        subdomain = query.get("subdomain", [""])[0]
        if status:
            items = [item for item in items if item.get("status") == status]
        if subdomain:
            items = [item for item in items if subdomain in str(item.get("subdomain") or "")]
        items.sort(key=lambda item: item.get("id") or 0, reverse=True)
        total = len(items)
        start = (page - 1) * per_page
        data = items[start:start + per_page]
        last = max(1, (total + per_page - 1) // per_page)
        self._json(200, {
            "data": data,
            "meta": {
                "current_page": page,
                "last_page": last,
                "per_page": per_page,
                "total": total,
                "from": start + 1 if data else None,
                "to": start + len(data) if data else None,
            },
        })

    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        if url.path == "/__stats":
            self._json(200, {
                "attempts": state["attempts"], "keys": state["keys"],
                "requests": state["requests"], "panel_keys": list(state["panel_keys"]),
                "panel_requests": state["panel_requests"],
                "panel_polls": state["panel_polls"], "imports": state["imports"],
            })
            return
        if url.path == "/api/v1/sandboxes/options":
            if not self._auth("sandboxes:read"):
                return
            self._json(200, {"data": {
                "durations_hours": [24, 72],
                "plugins": ["devkit", "fluentsnippets"],
                "sandbox_url": "http://127.0.0.1:18994",
                "max_duration_hours": 72,
            }})
            return
        if url.path == "/api/v1/sandboxes":
            if not self._auth("sandboxes:read"):
                return
            self._panel_list(url)
            return
        if url.path.startswith("/api/v1/sandboxes/"):
            if not self._auth("sandboxes:read"):
                return
            raw_id = url.path.rsplit("/", 1)[1]
            rec = state["sandboxes"].get(int(raw_id)) if raw_id.isdigit() else None
            if rec is None:
                self._json(404, {"code": "not_found", "message": "Sandbox not found."})
                return
            if rec.get("status") == "creating":
                state["panel_polls"] += 1
                rec["status"] = "active"
                rec["expires_at"] = expires(rec.get("duration_hours") or 24)
                rec["last_synced_at"] = now()
            self._json(200, {"data": rec})
            return
        if url.path.startswith("/api/v1/public/sites/"):
            uuid = url.path.rsplit("/", 1)[1]
            if uuid == "cccccccccccccccccccccccccccccccc":
                self._json(404, {"success": False, "code": "not_found", "error": "Not found."})
            else:
                self._json(200, {"site": site_for(UUID_TO_SUB.get(uuid, "demo"), uuid), "credentials": credentials()})
            return
        self._json(404, {"success": False, "code": "not_found", "error": "Not found."})

    def do_POST(self):
        path = urllib.parse.urlsplit(self.path).path
        if path == "/api/v1/sandboxes/import":
            if not self._auth("sandboxes:write"):
                return
            body = self._body()
            uuid = str(body.get("uuid") or "")
            sub = UUID_TO_SUB.get(uuid)
            if sub is None:
                self._json(404, {"code": "sandbox.not_found", "message": "Sandbox not found."})
                return
            existing = next((item for item in state["sandboxes"].values() if item.get("uuid") == uuid), None)
            if existing is not None:
                self._json(200, {"data": existing, "meta": {"created": False}})
                return
            sid = state["next_id"]
            state["next_id"] += 1
            rec = panel_site(sid, sub, uuid, "active", 24, "import")
            state["sandboxes"][sid] = rec
            state["imports"].append(uuid)
            self._json(201, {"data": rec, "meta": {"created": True}})
            return
        if path == "/api/v1/sandboxes":
            if not self._auth("sandboxes:write"):
                return
            body = self._body()
            sub = body.get("subdomain", "")
            key = self.headers.get("Idempotency-Key", "")
            signature = json.dumps(body, sort_keys=True)
            state["panel_requests"].append({"subdomain": sub, "key": key, "body": body})
            if sub == "panel-retry" and not state.get("panel_retry_failed"):
                state["panel_retry_failed"] = True
                self.close_connection = True
                return
            if key and key in state["panel_keys"]:
                sid, old_signature = state["panel_keys"][key]
                rec = state["sandboxes"][sid]
                if old_signature != signature:
                    self._json(409, {"code": "sandbox.idempotency_conflict", "message": "That idempotency key was used with different data."})
                    return
                code = 200 if rec.get("status") != "creating" else 202
                self._json(code, {"data": rec, "meta": {"idempotency_key": key, "created": False}})
                return
            if any(item.get("subdomain") == sub and item.get("status") in ("creating", "active")
                   for item in state["sandboxes"].values()):
                self._json(422, {"code": "sandbox.subdomain_taken", "message": "That subdomain is already in use."})
                return
            sid = state["next_id"]
            state["next_id"] += 1
            uuid = {
                "panel-demo": "1" * 32,
                "panel-retry": "2" * 32,
            }.get(sub, str(sid).zfill(32))
            rec = panel_site(sid, sub, uuid, "creating", int(body.get("duration_hours") or 24), "cli")
            state["sandboxes"][sid] = rec
            if key:
                state["panel_keys"][key] = (sid, signature)
            self._json(202, {"data": rec, "meta": {"idempotency_key": key, "created": True}})
            return
        if path != "/api/v1/public/sites":
            self._json(404, {"success": False, "code": "not_found", "error": "Not found."})
            return
        body = self._body()
        sub = body.get("subdomain", "")
        key = self.headers.get("Idempotency-Key", "")
        state["attempts"][sub] = state["attempts"].get(sub, 0) + 1
        state["keys"].append(key)
        state["requests"].append({"subdomain": sub, "key": key, "body": body})
        attempt = state["attempts"][sub]
        if sub == "retry-demo" and attempt == 1:
            self.close_connection = True
            return
        if sub == "pending-demo" and attempt <= 2:
            self.close_connection = True
            return
        if sub == "disabled":
            self._json(503, {"success": False, "code": "creation_disabled", "error": "Creation disabled."})
            return
        if sub == "duplicate":
            self._json(422, {"success": False, "code": "site.exists", "error": "The subdomain is already in use."})
            return
        if sub == "rate-demo":
            self._json(429, {"success": False, "code": "rate_limited", "error": "Too many requests."}, {"Retry-After": "7"})
            return
        uuid = {
            "demo": "a" * 32,
            "retry-demo": "d" * 32,
            "pending-demo": "e" * 32,
        }.get(sub, "f" * 32)
        self._json(201, {"site": site_for(sub, uuid), "credentials": credentials(), "request_id": "req-" + sub})

    def log_message(self, *a):
        pass

http.server.HTTPServer(("127.0.0.1", 18994), H).serve_forever()
PY
python3 "$tmpdir/stub.py" &
server_pid=$!
for _ in $(seq 1 50); do curl -s -m 2 http://127.0.0.1:18994/__stats >/dev/null 2>&1 && break; sleep 0.1; done
export PLAK_SANDBOX_URL="http://127.0.0.1:18994"

# --- create + local state ---
./plak.sh sandbox create demo --email me@example.test --plugin devkit --json > "$tmpdir/create.json" || fail "create"
python3 - "$tmpdir/create.json" <<'PY' || fail "create json"
import json, sys
d = json.load(open(sys.argv[1]))
assert d["site"]["uuid"] == "a" * 32, d
assert d["site"]["url"].startswith("https://demo.sandbox.test"), d
assert d["credentials"]["wordpress"]["password"] == "wp-secret", d
PY
python3 - "$PLAK_HOME/sandbox-sites.json" <<'PY' || fail "sandbox state"
import json, os, stat, sys
raw = open(sys.argv[1]).read()
assert "wp-secret" not in raw and "db-secret" not in raw, raw
mode = stat.S_IMODE(os.stat(sys.argv[1]).st_mode)
assert mode == 0o600, oct(mode)
d = json.loads(raw)
assert "demo" in d["sites"]["a" * 32]["subdomain"], d
assert not d.get("pending"), d
PY
./plak.sh sandbox list --json > "$tmpdir/list.json" || fail "list"
grep -q '"subdomain": "demo"' "$tmpdir/list.json" || fail "list row"
./plak.sh sandbox list > "$tmpdir/list.txt" || fail "list human"
grep -q "demo.sandbox.test" "$tmpdir/list.txt" || fail "list human row"

# --- show: credentials only with --secrets ---
./plak.sh sandbox show demo --json > "$tmpdir/show.json" || fail "show"
python3 - "$tmpdir/show.json" <<'PY' || fail "show hides credentials"
import json, sys
d = json.load(open(sys.argv[1]))
assert "credentials" not in d, d
assert d["site"]["status"] == "active", d
PY
./plak.sh sandbox show demo --secrets --json > "$tmpdir/show-secrets.json" || fail "show secrets"
grep -q "wp-secret" "$tmpdir/show-secrets.json" || fail "show secrets content"
grep -q "wp-secret" "$PLAK_HOME/sandbox-sites.json" && fail "show persisted credentials"

# --- import an existing /s/<uuid> ---
./plak.sh sandbox import "https://sandbox.test/s/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" > "$tmpdir/import.out" || fail "import"
grep -q "Imported sandbox imported.sandbox.test" "$tmpdir/import.out" || fail "import message"
./plak.sh sandbox import "https://sandbox.test/s/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" --json > "$tmpdir/import.json" || fail "import json"
python3 - "$tmpdir/import.json" <<'PY' || fail "import json safe"
import json, sys
raw = open(sys.argv[1]).read()
d = json.loads(raw)
assert d["imported"] is True, d
assert "wp-secret" not in raw and "db-secret" not in raw, raw
PY
./plak.sh sandbox list --json > "$tmpdir/list2.json" || fail "list after import"
grep -q "imported.sandbox.test" "$tmpdir/list2.json" || fail "imported not listed"

# --- one interrupted create is retried with the same key ---
./plak.sh sandbox create retry-demo --json > "$tmpdir/retry.json" || fail "retry create"
python3 - "$tmpdir/retry.json" <<'PY' || fail "retry json"
import json, sys
d = json.load(open(sys.argv[1]))
assert d["site"]["subdomain"] == "retry-demo", d
PY
python3 - "$(curl -fsS http://127.0.0.1:18994/__stats)" <<'PY' || fail "retry key"
import json, sys
s = json.loads(sys.argv[1])
keys = [item["key"] for item in s["requests"] if item["subdomain"] == "retry-demo"]
assert len(keys) == 2 and len(set(keys)) == 1, (keys, s)
PY

# --- pending retry after both attempts fail, then reuse the key ---
set +e
./plak.sh sandbox create pending-demo --json > "$tmpdir/pending-fail.json" 2> "$tmpdir/pending-fail.err"
pending_rc=$?
set -e
[ "$pending_rc" -ne 0 ] || fail "pending creation unexpectedly succeeded"
python3 - "$PLAK_HOME/sandbox-sites.json" <<'PY' || fail "pending state"
import json, sys
d = json.load(open(sys.argv[1]))
assert d["pending"]["pending-demo"]["idempotency_key"], d
PY
./plak.sh sandbox create pending-demo --json > "$tmpdir/pending-ok.json" || fail "pending resume"
python3 - "$(curl -fsS http://127.0.0.1:18994/__stats)" <<'PY' || fail "pending key reuse"
import json, sys
s = json.loads(sys.argv[1])
keys = [item["key"] for item in s["requests"] if item["subdomain"] == "pending-demo"]
assert len(keys) == 3 and len(set(keys)) == 1, (keys, s)
PY

# --- error mapping ---
./plak.sh sandbox create disabled > /dev/null 2> "$tmpdir/disabled.err" && fail "503 accepted"
grep -q "temporarily disabled" "$tmpdir/disabled.err" || fail "503 message"
./plak.sh sandbox create duplicate > /dev/null 2> "$tmpdir/duplicate.err" && fail "duplicate accepted"
grep -q "already in use" "$tmpdir/duplicate.err" || fail "duplicate message"
./plak.sh sandbox create rate-demo > /dev/null 2> "$tmpdir/rate.err" && fail "429 accepted"
grep -q "retry after 7s" "$tmpdir/rate.err" || fail "429 message"

# --- schema v2 and v1 -> v2 migration ---
python3 - "$PLAK_HOME/sandbox-sites.json" <<'PY' || fail "schema v2"
import json, sys
d = json.load(open(sys.argv[1]))
assert d["version"] == 2, d
rec = d["sites"]["a" * 32]
assert rec["origin"] == "cli" and rec["via"] == "direct", rec
assert rec["synced_at"] is None, rec
assert rec["duration_hours"] == 24, rec
assert rec["sandbox_url"].startswith("http"), rec
assert d["sites"]["b" * 32]["origin"] == "import", d
PY
mkdir -p "$tmpdir/v1home"
python3 - "$tmpdir/v1home/sandbox-sites.json" <<'PY' || fail "v1 fixture"
import datetime, json, sys
now = datetime.datetime.now(datetime.timezone.utc)
json.dump({"version": 1, "sites": {"f" * 32: {
    "uuid": "f" * 32, "subdomain": "legacy", "domain": "legacy.sandbox.test",
    "url": "https://legacy.sandbox.test", "public_url": "https://sandbox.test/s/" + "f" * 32,
    "expires_at": (now + datetime.timedelta(hours=24)).isoformat(),
    "created_at": now.isoformat(), "updated_at": now.isoformat(),
}}, "pending": {}}, open(sys.argv[1], "w"))
PY
PLAK_HOME="$tmpdir/v1home" ./plak.sh sandbox list --local --json > "$tmpdir/v1-list.json" || fail "v1 list"
python3 - "$tmpdir/v1home/sandbox-sites.json" <<'PY' || fail "v1 migrated"
import json, sys
d = json.load(open(sys.argv[1]))
assert d["version"] == 2, d
rec = d["sites"]["f" * 32]
assert rec["origin"] == "cli" and rec["via"] == "direct", rec
assert rec["synced_at"] is None and rec["duration_hours"] == 24, rec
PY
./plak.sh sandbox create offline-long --duration 7d > /dev/null 2> "$tmpdir/offline-long.err" && fail "extended offline accepted"
grep -q "require a connected panel" "$tmpdir/offline-long.err" || fail "extended offline message"

# --- connected panel: list merges local + panel ---
mkdir -p "$PLAK_HOME"
chmod 700 "$PLAK_HOME"
write_connection() {
    python3 - "$PLAK_HOME/connection.json" "$1" "$2" "$3" <<'PY'
import datetime, json, sys
path, panel, token, scopes = sys.argv[1:5]
json.dump({
    "panel_url": panel, "token": token,
    "user": {"id": 1, "name": "Tester", "email": "t@example.test"},
    "scopes": json.loads(scopes),
    "saved_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
}, open(path, "w"))
PY
    chmod 600 "$PLAK_HOME/connection.json"
}
write_connection "http://127.0.0.1:18994" "panel-test-token" '["sandboxes:read","sandboxes:write"]'
./plak.sh sandbox list --json > "$tmpdir/panel-list.json" || fail "panel list"
python3 - "$tmpdir/panel-list.json" <<'PY' || fail "panel list merge"
import json, sys
d = json.load(open(sys.argv[1]))
by_sub = {item["subdomain"]: item for item in d["data"]}
assert by_sub["panel-only"]["source"] == "panel", by_sub["panel-only"]
assert by_sub["demo"]["source"] == "cli" and by_sub["demo"]["pending_sync"] is True, by_sub["demo"]
assert by_sub["panel-only"]["panel"]["url"] == "http://127.0.0.1:18994", by_sub["panel-only"]
PY
./plak.sh sandbox list --local --json > "$tmpdir/local-only.json" || fail "list local"
grep -q "panel-only" "$tmpdir/local-only.json" && fail "panel-only leaked into --local"

# --- connected create with duration, polling and credentials ---
./plak.sh sandbox create panel-demo --duration 3d --email me@example.test --plugin devkit --poll 1 --json > "$tmpdir/panel-create.json" || fail "panel create"
python3 - "$tmpdir/panel-create.json" <<'PY' || fail "panel create json"
import json, sys
d = json.load(open(sys.argv[1]))
assert d["site"]["uuid"] == "1" * 32, d
assert d["site"]["status"] == "active" and d["site"]["duration_hours"] == 72, d
assert d["credentials"]["wordpress"]["password"] == "wp-secret", d
PY
python3 - "$PLAK_HOME/sandbox-sites.json" <<'PY' || fail "panel create state"
import json, stat, sys
raw = open(sys.argv[1]).read()
assert "wp-secret" not in raw and "db-secret" not in raw, raw
d = json.loads(raw)
rec = d["sites"]["1" * 32]
assert rec["via"] == "panel" and rec["panel_id"] and rec["panel_url"] == "http://127.0.0.1:18994", rec
assert rec["synced_at"] and rec["duration_hours"] == 72 and rec["origin"] == "cli", rec
assert stat.S_IMODE(__import__("os").stat(sys.argv[1]).st_mode) == 0o600
PY
python3 - "$(curl -fsS http://127.0.0.1:18994/__stats)" <<'PY' || fail "panel poll"
import json, sys
s = json.loads(sys.argv[1])
assert s["panel_polls"] >= 1, s
PY
./plak.sh sandbox create panel-human --duration 24h --poll 1 > "$tmpdir/panel-human.out" || fail "panel human create"
grep -q "Linked to your panel account" "$tmpdir/panel-human.out" || fail "panel human link"
grep -q "WordPress: admin-test" "$tmpdir/panel-human.out" || fail "panel human credentials"

# --- panel create retries a dropped connection with the same key ---
./plak.sh sandbox create panel-retry --duration 24h --poll 1 --json > "$tmpdir/panel-retry.json" || fail "panel retry"
python3 - "$(curl -fsS http://127.0.0.1:18994/__stats)" <<'PY' || fail "panel retry key"
import json, sys
s = json.loads(sys.argv[1])
keys = [item["key"] for item in s["panel_requests"] if item["subdomain"] == "panel-retry"]
assert len(keys) == 2 and len(set(keys)) == 1, (keys, s)
PY

# --- panel-only show and --refresh ---
./plak.sh sandbox show panel-only --json > "$tmpdir/panel-show.json" || fail "panel show"
python3 - "$tmpdir/panel-show.json" <<'PY' || fail "panel show json"
import json, sys
raw = open(sys.argv[1]).read()
d = json.loads(raw)
assert d["source"] == "panel" and d["site"]["uuid"] == "9" * 32, d
assert "credentials" not in d, d
assert "wp-secret" not in raw, raw
PY
./plak.sh sandbox show "$(python3 -c 'print("9" * 32)')" --json > "$tmpdir/panel-show-uuid.json" || fail "panel show uuid"
python3 - "$tmpdir/panel-show-uuid.json" <<'PY' || fail "panel show uuid json"
import json, sys
d = json.load(open(sys.argv[1]))
assert d["source"] == "panel" and d["site"]["subdomain"] == "panel-only", d
PY
mkdir -p "$tmpdir/bin"
printf '#!/bin/sh\nexit 0\n' > "$tmpdir/bin/xdg-open"
chmod +x "$tmpdir/bin/xdg-open"
PATH="$tmpdir/bin:$PATH" ./plak.sh sandbox open panel-only > "$tmpdir/panel-open.out" || fail "panel open"
grep -q "Opened https://panel-only.plak.cloud" "$tmpdir/panel-open.out" || fail "panel open url"
PATH="$tmpdir/bin:$PATH" ./plak.sh sandbox open "9" > /dev/null 2>&1 && fail "short panel id accepted as sandbox"
./plak.sh sandbox show panel-demo --refresh --json > "$tmpdir/panel-refresh.json" || fail "panel refresh"
python3 - "$tmpdir/panel-refresh.json" <<'PY' || fail "panel refresh json"
import json, sys
d = json.load(open(sys.argv[1]))
assert d["source"] == "panel" and d["site"]["status"] == "active", d
assert "credentials" not in d, d
PY

# --- duration and server-side scope errors ---
./plak.sh sandbox create too-long --duration 7d > /dev/null 2> "$tmpdir/too-long.err" && fail "disallowed duration accepted"
grep -q "not available for this account" "$tmpdir/too-long.err" || fail "duration message"
write_connection "http://127.0.0.1:18994" "read-only-token" '["sandboxes:read","sandboxes:write"]'
./plak.sh sandbox create scope-demo --duration 24h > /dev/null 2> "$tmpdir/scope.err" && fail "missing scope accepted"
grep -q "sandboxes:write" "$tmpdir/scope.err" || fail "scope message"
./plak.sh sandbox list --json > "$tmpdir/read-list.json" || fail "read scope list"
grep -q "panel-only" "$tmpdir/read-list.json" || fail "read scope list rows"

# --- sync dry-run, other-panel skip, then offline/imported sync ---
write_connection "http://127.0.0.1:18994" "panel-test-token" '["sandboxes:read","sandboxes:write"]'
./plak.sh sandbox sync --dry-run --json > "$tmpdir/sync-dry.json" || fail "sync dry run"
python3 - "$tmpdir/sync-dry.json" "$PLAK_HOME/sandbox-sites.json" <<'PY' || fail "sync dry run json"
import json, sys
out = json.load(open(sys.argv[1]))
assert out["dry_run"] is True, out
actions = {item["subdomain"]: item["action"] for item in out["data"]}
assert actions.get("demo") == "would_import", actions
state = json.load(open(sys.argv[2]))
assert state["sites"]["a" * 32]["synced_at"] is None, state["sites"]["a" * 32]
PY
python3 - "$PLAK_HOME/sandbox-sites.json" <<'PY' || fail "other panel fixture"
import json, sys
path = sys.argv[1]
d = json.load(open(path))
d["sites"]["7" * 32] = {
    "uuid": "7" * 32, "subdomain": "other-panel", "domain": "other-panel.sandbox.test",
    "url": "https://other-panel.sandbox.test", "public_url": None,
    "status": "active", "origin": "cli", "via": "direct",
    "sandbox_url": "http://127.0.0.1:18994", "synced_at": None,
    "panel_url": "https://other.example",
}
json.dump(d, open(path, "w"), indent=2, sort_keys=True)
PY
./plak.sh sandbox sync --only "$(python3 -c 'print("7" * 32)')" --json > "$tmpdir/sync-skip.json" || fail "sync other panel"
python3 - "$tmpdir/sync-skip.json" <<'PY' || fail "sync other panel json"
import json, sys
out = json.load(open(sys.argv[1]))
actions = {item["subdomain"]: item["action"] for item in out["data"]}
assert actions.get("other-panel") == "skipped", actions
PY
python3 - "$PLAK_HOME/sandbox-sites.json" <<'PY' || fail "other panel cleanup"
import json, sys
path = sys.argv[1]
d = json.load(open(path))
d["sites"].pop("7" * 32, None)
json.dump(d, open(path, "w"), indent=2, sort_keys=True)
PY
./plak.sh sandbox sync --json > "$tmpdir/sync.json" || fail "sync"
python3 - "$tmpdir/sync.json" "$PLAK_HOME/sandbox-sites.json" <<'PY' || fail "sync result"
import json, sys
out = json.load(open(sys.argv[1]))
actions = {item["subdomain"]: item["action"] for item in out["data"]}
for sub in ("demo", "imported", "retry-demo", "pending-demo"):
    assert actions.get(sub) == "imported", (sub, actions)
raw = open(sys.argv[2]).read()
assert "wp-secret" not in raw and "db-secret" not in raw, raw
state = json.loads(raw)
for uuid in ("a" * 32, "b" * 32, "d" * 32, "e" * 32):
    assert state["sites"][uuid]["synced_at"], (uuid, state["sites"][uuid])
    assert state["sites"][uuid]["panel_id"], (uuid, state["sites"][uuid])
PY
./plak.sh sandbox sync --json > "$tmpdir/sync2.json" || fail "sync twice"
grep -q '"data": \[\]' "$tmpdir/sync2.json" || fail "sync duplicated"
./plak.sh sandbox list --json > "$tmpdir/synced-list.json" || fail "synced list"
python3 - "$tmpdir/synced-list.json" <<'PY' || fail "synced list flags"
import json, sys
d = json.load(open(sys.argv[1]))
by_sub = {item["subdomain"]: item for item in d["data"]}
assert by_sub["demo"]["pending_sync"] is False, by_sub["demo"]
assert by_sub["demo"]["source"] == "cli", by_sub["demo"]
PY

# --- import --sync links a local import in one step ---
./plak.sh sandbox import "https://sandbox.test/s/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" --sync > "$tmpdir/import-sync.out" || fail "import sync"
grep -q "linked to the panel" "$tmpdir/import-sync.out" || fail "import sync message"
python3 - "$PLAK_HOME/sandbox-sites.json" <<'PY' || fail "import sync state"
import json, sys
d = json.load(open(sys.argv[1]))
assert d["sites"]["b" * 32]["synced_at"], d["sites"]["b" * 32]
PY

# --- sync marks a missing sandbox expired ---
python3 - "$PLAK_HOME/sandbox-sites.json" <<'PY' || fail "missing fixture"
import json, sys
path = sys.argv[1]
d = json.load(open(path))
d["sites"]["c" * 32] = {
    "uuid": "c" * 32, "subdomain": "gone-demo", "domain": "gone-demo.sandbox.test",
    "url": "https://gone-demo.sandbox.test", "public_url": None,
    "status": "active", "origin": "cli", "via": "direct",
    "sandbox_url": "http://127.0.0.1:18994", "synced_at": None,
}
json.dump(d, open(path, "w"), indent=2, sort_keys=True)
PY
./plak.sh sandbox sync --json > "$tmpdir/sync-gone.json" || fail "sync missing"
python3 - "$tmpdir/sync-gone.json" "$PLAK_HOME/sandbox-sites.json" <<'PY' || fail "sync missing state"
import json, sys
out = json.load(open(sys.argv[1]))
assert out["data"][0]["action"] == "expired", out
state = json.load(open(sys.argv[2]))
assert state["sites"]["c" * 32]["status"] == "expired", state["sites"]["c" * 32]
PY

# --- panel down: local list still works and warns ---
write_connection "http://127.0.0.1:18995" "panel-test-token" '["sandboxes:read","sandboxes:write"]'
./plak.sh sandbox list --json > "$tmpdir/panel-down.json" 2> "$tmpdir/panel-down.err" || fail "panel down list"
grep -q "Showing local sandboxes only" "$tmpdir/panel-down.err" || fail "panel down warning"
grep -q '"subdomain": "demo"' "$tmpdir/panel-down.json" || fail "panel down locals"
grep -q "panel-only" "$tmpdir/panel-down.json" && fail "panel-only survived panel down"

echo "sandbox tests passed"

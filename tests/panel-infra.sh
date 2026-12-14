#!/usr/bin/env bash
# CLI-43: panel Fase D site infra operations.
set -euo pipefail
ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT_DIR"
./compile.sh >/dev/null
for f in main shared/connect commands/connect commands/panel commands/panel-infra commands/panel-write shared/ui shared/validate; do bash -n "$f"; done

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

fail() { echo "panel-infra test failed: $1" >&2; exit 1; }

cat > "$tmpdir/stub.py" <<'PY'
import http.server, json, urllib.parse
WRITE = "infra-test-token"
APP = {"project": "wordpress"}
HTTPS_POSTS = []
HTTPS_OPS = {}
def https_pub(status, edge=True, proxied=False):
    return {"site_id": 0, "domain_id": 301, "hostname": "", "status": status, "edge_covered": edge,
            "record": {"id": "rec-x", "type": "A", "relative_name": "@", "name": "", "content": "203.0.113.10", "proxied": proxied, "provenance": "plak"},
            "desired": {"type": "A", "name": "@", "content": "203.0.113.10", "proxied": proxied, "ttl": 1},
            "confirmed": None, "previous_record": None, "previous_record_removal_available": False,
            "error_code": None, "retryable": False, "last_attempt_at": None, "published_at": None}
def https_site(sid, hostname, cert, op, pub, can_issue=True, needs_reconnect=False):
    if pub:
        pub["site_id"] = sid
        pub["hostname"] = hostname
        if pub.get("record"):
            pub["record"]["name"] = hostname
    return {"hostname": hostname, "wildcard": False, "certificate": cert, "operation": op,
            "dns_publication": pub, "can_issue": can_issue, "needs_reconnect": needs_reconnect}
SITES_HTTPS = {
    31: https_site(31, "infra.example",
        {"status": "active", "expires_at": "2027-01-01T00:00:00.000000Z", "serial_number": "04AB12CD", "ploi_certificate_id": 55},
        {"id": "op-31-old", "action": "issue", "status": "active", "error_code": None,
         "created_at": "2026-01-01T00:00:00.000000Z", "updated_at": "2026-01-01T00:00:00.000000Z"},
        https_pub("published", proxied=True)),
    32: https_site(32, "nocert.example", None, None,
        https_pub("manual", edge=False)),
    33: https_site(33, "old.example",
        {"status": "reconnect_required", "expires_at": "2026-06-01T00:00:00.000000Z", "serial_number": "04FF99", "ploi_certificate_id": 56},
        {"id": "op-33-old", "action": "renew", "status": "failed", "error_code": "authorization_revoked",
         "created_at": "2026-01-01T00:00:00.000000Z", "updated_at": "2026-01-01T00:00:00.000000Z"},
        https_pub("published"), needs_reconnect=True),
    34: https_site(34, "slow.example",
        {"status": "pending", "expires_at": None, "serial_number": None, "ploi_certificate_id": None},
        {"id": "op-34-live", "action": "issue", "status": "issuing", "error_code": None,
         "created_at": "2026-01-01T00:00:00.000000Z", "updated_at": "2026-01-01T00:00:00.000000Z"},
        https_pub("published", proxied=True)),
}
HTTPS_OPS["op-34-live"] = {"site": 34, "polls": 0}
HTTPS_OPS["op-33-old"] = {"site": 33, "polls": 99, "terminal": True}
def https_present(sid):
    return json.loads(json.dumps(SITES_HTTPS[sid]))
def https_advance(op_id):
    rec = HTTPS_OPS[op_id]
    if rec.get("terminal"):
        return https_present(rec["site"])
    rec["polls"] += 1
    sid = rec["site"]
    site = SITES_HTTPS[sid]
    if rec["polls"] >= 3:
        site["certificate"] = {"status": "active", "expires_at": "2027-01-01T00:00:00.000000Z",
                               "serial_number": "04CD34", "ploi_certificate_id": 77}
        site["operation"] = {"id": op_id, "action": rec.get("action", "issue"), "status": "active",
                             "error_code": None, "created_at": "2026-01-01T00:00:00.000000Z",
                             "updated_at": "2026-01-02T00:00:00.000000Z"}
    else:
        site["operation"] = {"id": op_id, "action": rec.get("action", "issue"), "status": "issuing",
                             "error_code": None, "created_at": "2026-01-01T00:00:00.000000Z",
                             "updated_at": "2026-01-01T00:00:00.000000Z"}
    return https_present(sid)
class H(http.server.BaseHTTPRequestHandler):
    def _json(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def _auth(self, write=False):
        auth = self.headers.get("Authorization", "")
        if auth != "Bearer " + WRITE and auth != "Bearer ro-token":
            return "bad"
        if write and auth != "Bearer " + WRITE:
            return "ro"
        return "ok"
    def _body(self):
        raw = getattr(self, "_raw_body", None)
        if raw is None:
            length = int(self.headers.get("Content-Length", 0))
            raw = self.rfile.read(length) if length else b"{}"
        try:
            return json.loads(raw)
        except Exception:
            return {}
    def do_GET(self):
        if urllib.parse.urlsplit(self.path).path == "/__stats":
            self._json(200, {"https_posts": HTTPS_POSTS})
            return
        a = self._auth()
        if a == "bad":
            self._json(401, {"code": "personal_token.invalid", "message": "x", "hint": "y"})
            return
        tail = urllib.parse.urlsplit(self.path).path
        if tail == "/api/v1/sites":
            self._json(200, {"current_page": 1, "per_page": 100, "total": 1, "last_page": 1,
                             "data": [{"id": 31, "domain": "infra.example", "status": "active"}]})
        elif tail.endswith("/databases"):
            self._json(200, {"current_page": 1, "total": 1, "last_page": 1, "data": [{"id": 7, "name": "infra_db", "status": "active"}]})
        elif tail.endswith("/cronjobs"):
            self._json(200, {"current_page": 1, "total": 1, "last_page": 1, "data": [{"id": 8, "command": "* * * * * php artisan schedule:run"}]})
        elif tail.endswith("/certificates"):
            self._json(200, {"current_page": 1, "total": 1, "last_page": 1, "data": [{"id": 9, "type": "letsencrypt", "domain": "infra.example"}]})
        elif tail.endswith("/redirects"):
            self._json(200, {"current_page": 1, "total": 1, "last_page": 1, "data": [{"id": 10, "redirect_from": "/old", "redirect_to": "/new"}]})
        elif tail.endswith("/aliases"):
            self._json(200, {"data": ["alias.example"]})
        elif tail.endswith("/dns/records"):
            self._json(200, {"data": [{"id": "cf1", "type": "A", "name": "infra.example", "content": "1.2.3.4"}]})
        elif tail.endswith("/auth-users"):
            self._json(200, {"data": [{"id": 11, "name": "plak"}]})
        elif tail.endswith("/cache"):
            self._json(200, {"data": {"fastcgi_cache_enabled": True, "opcache_enabled": True}})
        elif tail.endswith("/apps"):
            self._json(200, {"project": APP["project"], "wordpress_setup_completed": True})
        elif "/https/operations/" in tail:
            import re
            m = re.match(r"^/api/v1/(?:accounts/\d+/)?sites/(\d+)/https/operations/([^/]+)$", tail)
            if not m or m.group(2) not in HTTPS_OPS:
                self._json(404, {"code": "not_found", "message": "Operation not found.", "hint": ""})
            else:
                self._json(200, {"data": https_advance(m.group(2))})
        elif "/https" in tail:
            import re
            m = re.match(r"^/api/v1/(?:accounts/\d+/)?sites/(\d+)/https$", tail)
            if not m or int(m.group(1)) not in SITES_HTTPS:
                self._json(404, {"code": "not_found", "message": "Not found.", "hint": ""})
            else:
                self._json(200, {"data": https_present(int(m.group(1)))})
        else:
            self._json(404, {"code": "not_found", "message": "Not found.", "hint": ""})
    def do_POST(self):
        length = int(self.headers.get("Content-Length", 0))
        raw = self.rfile.read(length)
        self._raw_body = raw
        a = self._auth(write=True)
        if a == "bad":
            self._json(401, {"code": "personal_token.invalid", "message": "x", "hint": "y"})
            return
        if a == "ro":
            self._json(403, {"code": "personal_token.forbidden", "message": "Forbidden.", "hint": ""})
            return
        tail = urllib.parse.urlsplit(self.path).path
        body = self._body()
        if tail.endswith("/databases"):
            self._json(201, {"id": 7, "name": "infra_" + body["name"], "user_name": body["user_name"], "status": "active"})
        elif tail.endswith("/cronjobs"):
            self._json(201, {"id": 8, "command": body["command"]})
        elif tail.endswith("/certificates"):
            if body.get("type") == "bogus":
                self._json(422, {"code": "certificate.invalid_type", "message": "Bad type.", "hint": ""})
            else:
                self._json(201, {"id": 9, "type": body["type"], "domain": body.get("domain", "infra.example")})
        elif tail.endswith("/redirects"):
            self._json(201, {"id": 10, "redirect_from": body["redirect_from"], "redirect_to": body["redirect_to"], "type": body["type"]})
        elif tail.endswith("/aliases"):
            self._json(201, {"data": ["alias.example", body["domain"]]})
        elif tail.endswith("/dns"):
            self._json(201, {"id": "cf2", "type": body["type"], "name": body["name"], "content": body["content"]})
        elif tail.endswith("/auth-users"):
            self._json(201, {"id": 12, "name": body["name"]})
        elif tail.endswith("/cache/enable"):
            self._json(200, {"data": {"message": "Enabled."}})
        elif tail.endswith("/cache/flush"):
            self._json(200, {"data": {"message": "Flushed."}})
        elif tail.endswith("/cache/opcache/refresh"):
            self._json(200, {"opcache": "refreshed"})
        elif tail.endswith("/apps"):
            APP["project"] = body["type"]
            self._json(202, {"project": body["type"], "status": "installing"})
        elif "/https/operations" in tail:
            import re
            m = re.match(r"^/api/v1/(?:accounts/\d+/)?sites/(\d+)/https/operations$", tail)
            if not m or int(m.group(1)) not in SITES_HTTPS:
                self._json(404, {"code": "not_found", "message": "Not found.", "hint": ""})
                return
            sid = int(m.group(1))
            HTTPS_POSTS.append({"path": tail, "body": body})
            if sid == 33:
                self._json(403, {"code": "domain.origin_not_permitted", "message": "Not permitted.", "retryable": False})
                return
            if body.get("action") not in ("issue", "renew"):
                self._json(422, {"code": "domain.tls_invalid", "message": "Invalid.", "retryable": False})
                return
            op_id = "op-%d-%d" % (sid, len(HTTPS_POSTS))
            HTTPS_OPS[op_id] = {"site": sid, "polls": 0, "action": body.get("action")}
            site = SITES_HTTPS[sid]
            site["certificate"] = {"status": "pending", "expires_at": None, "serial_number": None, "ploi_certificate_id": None}
            site["operation"] = {"id": op_id, "action": body.get("action"), "status": "queued", "error_code": None,
                                 "created_at": "2026-01-01T00:00:00.000000Z", "updated_at": "2026-01-01T00:00:00.000000Z"}
            site["wildcard"] = bool(body.get("wildcard"))
            self._json(202, {"data": https_present(sid)})
        else:
            self._json(404, {"code": "not_found", "message": "Not found.", "hint": ""})
    def do_PUT(self):
        a = self._auth(write=True)
        if a == "ro":
            self._json(403, {"code": "personal_token.forbidden", "message": "Forbidden.", "hint": ""})
            return
        if a == "bad":
            self._json(401, {"code": "personal_token.invalid", "message": "x", "hint": "y"})
            return
        tail = urllib.parse.urlsplit(self.path).path
        body = self._body()
        if "/dns/" in tail:
            self._json(200, {"id": tail.rsplit("/", 1)[1], "type": body["type"], "name": body["name"], "content": body["content"]})
        else:
            self._json(404, {"code": "not_found", "message": "Not found.", "hint": ""})
    def do_DELETE(self):
        a = self._auth(write=True)
        if a == "ro":
            self._json(403, {"code": "personal_token.forbidden", "message": "Forbidden.", "hint": ""})
            return
        if a == "bad":
            self._json(401, {"code": "personal_token.invalid", "message": "x", "hint": "y"})
            return
        tail = urllib.parse.urlsplit(self.path).path
        if tail.endswith("/cache/disable"):
            self._json(200, {"data": {"message": "Disabled."}})
        elif tail.endswith("/apps"):
            APP["project"] = None
            self._json(202, {"project": None, "status": "uninstalling"})
        elif "/dns/" in tail or "/aliases/" in tail or "/auth-users/" in tail:
            self._json(200, {"data": {"deleted": True}})
        elif any(tail.endswith("/" + r + "/" + str(i)) for r, i in [("databases", 7), ("cronjobs", 8), ("certificates", 9), ("redirects", 10)]):
            self._json(200, {"data": {"deleted": True}})
        else:
            self._json(404, {"code": "not_found", "message": "Not found.", "hint": ""})
    def log_message(self, *a):
        pass
http.server.HTTPServer(("127.0.0.1", 18948), H).serve_forever()
PY
PORT=$(( (RANDOM % 2000) + 21000 ))
sed -i "s/18948/$PORT/" "$tmpdir/stub.py"
python3 "$tmpdir/stub.py" &
server_pid=$!
for _ in $(seq 1 50); do curl -s -m 2 "http://127.0.0.1:$PORT/api/v1/sites" >/dev/null 2>&1 && break; sleep 0.1; done

PANEL="http://127.0.0.1:$PORT"
seed_conn() {
    python3 - "$1" <<PY
import json, sys
json.dump({"panel_url": "$PANEL", "token": sys.argv[1],
           "user": {"id": 1, "name": "T", "email": "t@example.test"},
           "saved_at": "2026-01-01T00:00:00+00:00"},
          open("$PLAK_HOME/connection.json", "w"))
PY
}
mkdir -p "$PLAK_HOME" && chmod 700 "$PLAK_HOME"
seed_conn "infra-test-token"
chmod 600 "$PLAK_HOME/connection.json"

# --- databases ---
./plak.sh panel db-list infra.example > "$tmpdir/db.txt" || fail "db-list"
grep -q infra_db "$tmpdir/db.txt" || fail "db rows"
./plak.sh panel db-add infra.example --name app --user appu --password secretpw --json > "$tmpdir/dbadd.json" || fail "db-add"
grep -q infra_app "$tmpdir/dbadd.json" || fail "db-add json"
./plak.sh panel db-del infra.example 7 --yes --json > "$tmpdir/pipe1.out" || fail "db-del"
grep -q deleted "$tmpdir/pipe1.out" || fail "db-del output"

# --- cronjobs ---
./plak.sh panel cron-list infra.example > "$tmpdir/cron.txt" || fail "cron-list"
grep -q schedule:run "$tmpdir/cron.txt" || fail "cron rows"
./plak.sh panel cron-add infra.example --command "php artisan queue:work" --json > "$tmpdir/pipe2.out" || fail "cron-add"
grep -q queue:work "$tmpdir/pipe2.out" || fail "cron-add output"
./plak.sh panel cron-del infra.example 8 --yes --json > "$tmpdir/pipe3.out" || fail "cron-del"
grep -q deleted "$tmpdir/pipe3.out" || fail "cron-del output"

# --- certificates ---
./plak.sh panel cert-list infra.example > "$tmpdir/cert.txt" || fail "cert-list"
grep -q letsencrypt "$tmpdir/cert.txt" || fail "cert rows"
./plak.sh panel cert-add infra.example --type letsencrypt --domain infra.example --json > "$tmpdir/pipe4.out" || fail "cert-add"
grep -q letsencrypt "$tmpdir/pipe4.out" || fail "cert-add output"
./plak.sh panel cert-add infra.example --type bogus 2>/dev/null && fail "bad cert type accepted"
./plak.sh panel cert-del infra.example 9 --yes --json > "$tmpdir/pipe5.out" || fail "cert-del"
grep -q deleted "$tmpdir/pipe5.out" || fail "cert-del output"

# --- redirects ---
./plak.sh panel redirect-list infra.example > "$tmpdir/redir.txt" || fail "redirect-list"
grep -q /old "$tmpdir/redir.txt" || fail "redirect rows"
./plak.sh panel redirect-add infra.example --from /a --to /b --type permanent --json > "$tmpdir/pipe6.out" || fail "redirect-add"
grep -q /a "$tmpdir/pipe6.out" || fail "redirect-add output"
./plak.sh panel redirect-del infra.example 10 --yes --json > "$tmpdir/pipe7.out" || fail "redirect-del"
grep -q deleted "$tmpdir/pipe7.out" || fail "redirect-del output"

# --- aliases ---
./plak.sh panel alias-list infra.example > "$tmpdir/al.txt" || fail "alias-list"
grep -q alias.example "$tmpdir/al.txt" || fail "alias rows"
./plak.sh panel alias-add infra.example --domain new.example --json > "$tmpdir/pipe8.out" || fail "alias-add"
grep -q new.example "$tmpdir/pipe8.out" || fail "alias-add output"
./plak.sh panel alias-del infra.example alias.example --yes --json > "$tmpdir/pipe9.out" || fail "alias-del"
grep -q deleted "$tmpdir/pipe9.out" || fail "alias-del output"

# --- dns ---
./plak.sh panel dns-list infra.example > "$tmpdir/dns.txt" || fail "dns-list"
grep -q 1.2.3.4 "$tmpdir/dns.txt" || fail "dns rows"
./plak.sh panel dns-add infra.example --type A --name sub --content 5.6.7.8 --json > "$tmpdir/pipe10.out" || fail "dns-add"
grep -q sub "$tmpdir/pipe10.out" || fail "dns-add output"
./plak.sh panel dns-update infra.example cf1 --type A --name infra.example --content 9.9.9.9 --json > "$tmpdir/pipe11.out" || fail "dns-update"
grep -q 9.9.9.9 "$tmpdir/pipe11.out" || fail "dns-update output"
./plak.sh panel dns-del infra.example cf1 --yes --json > "$tmpdir/pipe12.out" || fail "dns-del"
grep -q deleted "$tmpdir/pipe12.out" || fail "dns-del output"

# --- auth users ---
./plak.sh panel authuser-list infra.example > "$tmpdir/auth.txt" || fail "authuser-list"
grep -q plak "$tmpdir/auth.txt" || fail "auth rows"
./plak.sh panel authuser-add infra.example --name deploy --password pw --json > "$tmpdir/pipe13.out" || fail "authuser-add"
grep -q deploy "$tmpdir/pipe13.out" || fail "authuser-add output"
./plak.sh panel authuser-del infra.example 11 --yes --json > "$tmpdir/pipe14.out" || fail "authuser-del"
grep -q deleted "$tmpdir/pipe14.out" || fail "authuser-del output"

# --- cache ---
./plak.sh panel cache-info infra.example > "$tmpdir/cache.txt" || fail "cache-info"
grep -q fastcgi_cache_enabled "$tmpdir/cache.txt" || fail "cache rows"
./plak.sh panel cache-enable infra.example --yes --json > "$tmpdir/pipe15.out" || fail "cache-enable"
grep -q Enabled "$tmpdir/pipe15.out" || fail "cache-enable output"
./plak.sh panel cache-disable infra.example --yes --json > "$tmpdir/pipe16.out" || fail "cache-disable"
grep -q Disabled "$tmpdir/pipe16.out" || fail "cache-disable output"
./plak.sh panel cache-flush infra.example --yes --json > "$tmpdir/pipe17.out" || fail "cache-flush"
grep -q Flushed "$tmpdir/pipe17.out" || fail "cache-flush output"
./plak.sh panel cache-opcache-refresh infra.example --yes --json > "$tmpdir/pipe18.out" || fail "opcache-refresh"
grep -q refreshed "$tmpdir/pipe18.out" || fail "opcache-refresh output"

# --- apps ---
./plak.sh panel app-info infra.example > "$tmpdir/app.txt" || fail "app-info"
grep -q wordpress "$tmpdir/app.txt" || fail "app rows"
./plak.sh panel app-install infra.example --type wordpress --poll 1 --wait 10 --json > "$tmpdir/appinstall.json" || fail "app-install"
grep -q installed "$tmpdir/appinstall.json" || fail "app-install poll"
./plak.sh panel app-uninstall infra.example --yes --json > "$tmpdir/appun.json" || fail "app-uninstall"
grep -q uninstalled "$tmpdir/appun.json" || fail "app-uninstall poll"

# --- HTTPS / origin certificate (CLI-62) ---
https_posts_count() { curl -fsS "$PANEL/__stats" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["https_posts"]))'; }

./plak.sh panel site-https infra.example > "$tmpdir/https31.txt" || fail "site-https show"
grep -q "Origin certificate: active" "$tmpdir/https31.txt" || fail "https cert active"
grep -q "Edge coverage confirmed" "$tmpdir/https31.txt" || fail "https edge line"
grep -q "expires 2027" "$tmpdir/https31.txt" || fail "https expiry"
./plak.sh panel site-https 31 --json > "$tmpdir/https31.json" || fail "site-https json"
python3 - "$tmpdir/https31.json" <<'PY' || fail "https json shape"
import json, sys
raw = open(sys.argv[1]).read()
r = json.loads(raw)
assert r["site_id"] == 31, r
assert r["https"]["certificate"]["status"] == "active", r
assert r["https"]["operation"]["status"] == "active", r
assert r["https"]["dns_publication"]["edge_covered"] is True, r
assert "BEGIN" not in raw and "PRIVATE KEY" not in raw, raw
PY
./plak.sh panel site-https-operation 31 op-nope 2>/dev/null && fail "missing operation accepted"

https_before=$(https_posts_count)
./plak.sh panel site-https-issue 32 --poll 1 --wait 20 --json > "$tmpdir/https-issue32.json" || fail "site-https-issue 32"
python3 - "$tmpdir/https-issue32.json" <<'PY' || fail "issue json"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["https"]["operation"]["status"] == "active", r
assert r["https"]["certificate"]["status"] == "active", r
assert "timed_out" not in r, r
PY
[ $(( $(https_posts_count) - https_before )) = "1" ] || fail "issue posts"
curl -fsS "$PANEL/__stats" > "$tmpdir/https-stats.json" || fail "https stats"
python3 - "$tmpdir/https-stats.json" <<'PY' || fail "issue post path/body"
import json, sys
posts = json.load(open(sys.argv[1]))["https_posts"]
rec = [p for p in posts if "/sites/32/" in p["path"]][-1]
assert rec["path"] == "/api/v1/sites/32/https/operations", rec
assert rec["body"] == {"action": "issue"}, rec
PY

# already-running operation is followed, never duplicated
./plak.sh panel site-https-issue 34 --poll 1 --wait 20 --json > "$tmpdir/https-issue34.json" || fail "site-https-issue resumes"
python3 - "$tmpdir/https-issue34.json" <<'PY' || fail "resume json"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["https"]["operation"]["id"] == "op-34-live", r
assert r["https"]["operation"]["status"] == "active", r
PY
curl -fsS "$PANEL/__stats" | python3 -c '
import json, sys
posts = json.load(sys.stdin)["https_posts"]
assert not [p for p in posts if "/sites/34/" in p["path"]], posts
' || fail "duplicate issuance started for in-progress site"

# timeout while polling, then resume through the operation command (GET only)
./plak.sh panel site-https-issue 32 --wait 0 --json > "$tmpdir/https-issue32b.json" || fail "site-https-issue wait 0"
op32=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["https"]["operation"]["id"])' "$tmpdir/https-issue32b.json")
https_before=$(https_posts_count)
set +e
./plak.sh panel site-https-operation 32 "$op32" --wait 1 --poll 1 --json > "$tmpdir/https-timeout.json" 2>/dev/null
https_timeout_rc=$?
set -e
[ "$https_timeout_rc" = "3" ] || fail "https operation timeout rc"
python3 - "$tmpdir/https-timeout.json" "$op32" <<'PY' || fail "https timeout json"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["timed_out"] is True, r
assert r["resume_command"].startswith("plak panel site-https-operation 32 %s" % sys.argv[2]), r
PY
./plak.sh panel site-https-operation 32 "$op32" --wait 20 --poll 1 --json > "$tmpdir/https-resumed.json" || fail "https operation resume"
python3 - "$tmpdir/https-resumed.json" <<'PY' || fail "https resumed json"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["https"]["operation"]["status"] == "active", r
PY
[ "$(https_posts_count)" = "$https_before" ] || fail "operation polling started a new issuance"

# DNS-only diagnosis: origin certificate serves HTTPS, none issued yet on 32 pre-issue state is covered by issue flow above; failed operation is terminal
set +e
./plak.sh panel site-https-operation 33 op-33-old --wait 5 --poll 1 --json > "$tmpdir/https-failed.json" 2>/dev/null
https_failed_rc=$?
set -e
[ "$https_failed_rc" = "1" ] || fail "failed operation rc"
python3 - "$tmpdir/https-failed.json" <<'PY' || fail "failed operation json"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["https"]["operation"]["status"] == "failed", r
assert r["https"]["operation"]["error_code"] == "authorization_revoked", r
PY

./plak.sh panel site-https 32 > "$tmpdir/https32.txt" || fail "site-https dns-only show"
grep -q "Visitors reach the origin directly (DNS-only)" "$tmpdir/https32.txt" || fail "dns-only diagnosis line"
grep -q "Origin certificate: active" "$tmpdir/https32.txt" || fail "dns-only origin cert line"

# reconnect-required: explained, and issuance is not even attempted
./plak.sh panel site-https 33 > "$tmpdir/https33.txt" || fail "site-https reconnect show"
grep -q "Reconnect required" "$tmpdir/https33.txt" || fail "reconnect explanation"
https_before=$(https_posts_count)
./plak.sh panel site-https-issue 33 --wait 0 2>"$tmpdir/https33.err" && fail "issue on reconnect-required site accepted"
grep -qi "reconnect" "$tmpdir/https33.err" || fail "reconnect guidance"
[ "$(https_posts_count)" = "$https_before" ] || fail "reconnect-required issuance attempted"

# account-scoped issuance keeps the account in every request
./plak.sh panel site-https-issue 32 --account 77 --wait 0 --json > "$tmpdir/https-acct.json" || fail "site-https-issue account"
python3 - "$tmpdir/https-acct.json" <<'PY' || fail "https account json"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["account_id"] == 77, r
assert r["https"]["operation"]["status"] == "queued", r
PY
curl -fsS "$PANEL/__stats" | python3 -c '
import json, sys
posts = json.load(sys.stdin)["https_posts"]
assert posts[-1]["path"] == "/api/v1/accounts/77/sites/32/https/operations", posts[-1]
' || fail "https account path"

# read-only token cannot start issuance (site 31: no operation in progress)
seed_conn "ro-token"
./plak.sh panel site-https-issue 31 --wait 0 2>"$tmpdir/https-ro.err" && fail "ro-token issuance accepted"
grep -q "sites:write" "$tmpdir/https-ro.err" || fail "ro issuance guidance includes sites:write"
seed_conn "infra-test-token"
chmod 600 "$PLAK_HOME/connection.json"

# --- read-only denied ---
seed_conn "ro-token"
./plak.sh panel db-add infra.example --name x --user y --password z 2>/dev/null && fail "ro-token accepted"

echo "panel-infra tests passed"

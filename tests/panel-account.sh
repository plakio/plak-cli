#!/usr/bin/env bash
# Cuentas V1: explicit --account context, shared equivalents and no fallback.
set -euo pipefail
ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT_DIR"
./compile.sh >/dev/null
for f in main shared/connect shared/panel-context shared/panel-migrate commands/connect commands/panel commands/panel-write commands/panel-link shared/ui shared/validate; do bash -n "$f"; done

tmpdir=$(mktemp -d)
server_pid=""
cleanup() {
    [ -n "$server_pid" ] && kill "$server_pid" 2>/dev/null || true
    rm -rf "$tmpdir"
}
trap cleanup EXIT

export PLAK_NO_PATH_PRELUDE=1
export HOME="$tmpdir/home"
mkdir -p "$HOME/.ssh" "$HOME/Plak/Sites/mysite.localhost" "$tmpdir/bin"
export PLAK_HOME="$HOME/.plak"
export PLAK_SSH_CONFIG="$HOME/.ssh/config"
export PATH="$tmpdir/bin:$PATH"
source ./plak.sh >/dev/null

fail() { echo "panel-account test failed: $1" >&2; exit 1; }

cat > "$tmpdir/bin/ssh" <<'SSH'
#!/usr/bin/env bash
if [[ "$*" == *"/home/plak/shared-one.example/public"* && "$*" == *"wp-config.php"* ]]; then
    printf wordpress
    exit 0
fi
exit 3
SSH
chmod +x "$tmpdir/bin/ssh"

cat > "$tmpdir/stub.py" <<'PY'
import http.server, json, urllib.parse, datetime

TOKEN = "account-test-token"
state = {
    "personal_site_gets": 0,
    "personal_server_gets": 0,
    "personal_purchase_posts": 0,
    "account_site_gets": 0,
    "account_server_gets": 0,
    "account_purchase_posts": 0,
    "link_key_posts": 0,
    "wrong_paths": [],
    "delete_bodies": [],
    "confirmations": {},
    "purchases": {},
    "next_account_id": 702,
    "revoked": False,
}
SITES = [
    {"id": 71, "domain": "shared-one.example", "status": "active", "project": "wordpress", "php_version": "8.4"},
    {"id": 72, "domain": "shared-two.example", "status": "active", "project": "html", "php_version": "8.4"},
]
SERVERS = [
    {"id": 81, "name": "shared-a", "status": "active"},
    {"id": 82, "name": "shared-b", "status": "active"},
]

def now():
    return datetime.datetime.now(datetime.timezone.utc).isoformat()

def page(items, query):
    per = max(1, min(100, int(query.get("per_page", 25))))
    current = max(1, int(query.get("page", 1)))
    last = max(1, -(-len(items) // per))
    return {"current_page": current, "per_page": per, "total": len(items), "last_page": last,
            "data": items[(current - 1) * per:current * per]}

def purchase(account, req_id):
    for (acct, _key), rec in state["purchases"].items():
        if acct == account and rec["id"] == req_id:
            return rec
    return None

class H(http.server.BaseHTTPRequestHandler):
    def _json(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _body(self):
        length = int(self.headers.get("Content-Length", 0))
        raw = self.rfile.read(length) if length else b"{}"
        try:
            return json.loads(raw or b"{}")
        except Exception:
            return {}

    def _parts(self):
        url = urllib.parse.urlsplit(self.path)
        return url.path.strip("/").split("/"), dict(urllib.parse.parse_qsl(url.query))

    def _account(self, parts):
        if len(parts) >= 4 and parts[:3] == ["api", "v1", "accounts"] and parts[3].isdigit():
            return int(parts[3])
        return None

    def do_GET(self):
        parts, query = self._parts()
        if parts == ["__stats"]:
            snapshot = dict(state)
            snapshot["purchases"] = [
                {"account": account, "id": rec["id"], "name": rec["name"]}
                for (account, _key), rec in state["purchases"].items()
            ]
            self._json(200, snapshot)
            return
        if self.headers.get("Authorization", "") != "Bearer " + TOKEN:
            self._json(401, {"code": "personal_token.invalid", "message": "x", "hint": "y"})
            return
        if parts == ["api", "v1", "accounts"]:
            self._json(200, {"data": [
                {"id": 1, "name": "T", "role": "owner", "personal": True},
                {"id": 7, "name": "Agency", "role": "member", "personal": False},
            ]})
            return
        if parts == ["api", "v1", "sites"]:
            state["personal_site_gets"] += 1
            self._json(200, page([{"id": 11, "domain": "personal.example", "status": "active",
                                   "project": "wordpress", "php_version": "8.4"}], query))
            return
        if parts == ["api", "v1", "servers"]:
            state["personal_server_gets"] += 1
            self._json(200, page([{"id": 21, "name": "personal-a", "status": "active"}], query))
            return
        account = self._account(parts)
        if account == 8:
            self._json(403, {"code": "personal_token.forbidden", "message": "Forbidden.", "hint": ""})
            return
        if account == 9:
            self._json(404, {"code": "not_found", "message": "Not found.", "hint": ""})
            return
        if account != 7:
            state["wrong_paths"].append(self.path)
            self._json(404, {"code": "not_found", "message": "Not found.", "hint": ""})
            return
        rest = parts[4:]
        if rest == ["sites"]:
            state["account_site_gets"] += 1
            if state["revoked"]:
                self._json(403, {"code": "personal_token.forbidden", "message": "Forbidden.", "hint": ""})
                return
            self._json(200, page(SITES, query))
        elif rest and rest[0] == "sites" and len(rest) == 2 and rest[1] in ("71", "72"):
            if state["revoked"]:
                self._json(403, {"code": "personal_token.forbidden", "message": "Forbidden.", "hint": ""})
                return
            site = next(s for s in SITES if str(s["id"]) == rest[1])
            self._json(200, {"data": site})
        elif rest == ["sites", "71", "connection"]:
            self._json(200, {"data": {
                "site": {"id": 71, "domain": "shared-one.example", "status": "active", "project": "wordpress"},
                "server": {"ip": "203.0.113.7", "ssh_port": 22},
                "system_users": [{"name": "plak", "sudo": False}],
                "wordpress_path": None,
                "path_hint": "hint",
            }})
        elif rest == ["sites", "72", "deletion"]:
            state["confirmations"]["site"] = "site-confirmation"
            self._json(200, {"data": {"site": {"id": 72, "domain": "shared-two.example"},
                                      "local_counts": {}, "remote_counts": {}, "confirmation": "site-confirmation"}})
        elif rest == ["sites", "71", "databases", "91", "deletion"]:
            state["confirmations"]["database"] = "db-confirmation"
            self._json(200, {"data": {"database": {"id": 91, "name": "shared_db"},
                                      "local_users_count": 0, "remote_users_count": 0,
                                      "confirmation": "db-confirmation"}})
        elif rest == ["servers"]:
            state["account_server_gets"] += 1
            self._json(200, page(SERVERS, query))
        elif rest and rest[0] == "servers" and len(rest) == 2 and rest[1] in ("81", "82"):
            server = next(s for s in SERVERS if str(s["id"]) == rest[1])
            self._json(200, {"data": server})
        elif rest == ["servers", "81", "services"]:
            self._json(200, {"data": [{"name": "nginx", "status": "running"}]})
        elif rest == ["servers", "82", "deletion"]:
            state["confirmations"]["server"] = "server-confirmation"
            self._json(200, {"data": {"server": {"id": 82, "name": "shared-b"},
                                      "local_counts": {}, "remote_counts": {}, "requires_review": False,
                                      "confirmation": "server-confirmation"}})
        elif rest == ["billing", "offers"]:
            self._json(200, {"data": [{
                "offer_id": 12, "code": "HE-ARM-4GB", "display_name": "HE-ARM-4GB",
                "family": "arm", "family_label": "ARM",
                "specs": {"ram_gb": 4, "vcpu": 2, "disk_gb": 40},
                "provider": "Hetzner Cloud", "plan": "(cax11)",
                "price": {"amount_cents": 4000, "currency": "usd", "interval": "month", "interval_count": 1},
                "region": {"id": 13, "label": "Falkenstein DC Park 1"},
            }]})
        elif rest and rest[:2] == ["billing", "purchase-requests"] and len(rest) == 3 and rest[2].isdigit():
            rec = purchase(7, int(rest[2]))
            if rec is None:
                self._json(404, {"code": "not_found", "message": "Not found.", "hint": ""})
                return
            self._json(200, {"data": {
                "id": rec["id"], "name": rec["name"],
                "status": "fulfilled" if rec["name"] == "with-detail" else "pending_approval",
                "configuration": {"os_type": "ubuntu-24-04-lts", "database_type": "mysql",
                                  "php_version": "8.4", "offer": "HE-ARM-4GB",
                                  "provider": "Hetzner Cloud", "region": "Falkenstein DC Park 1"},
                "rejection_reason": None, "created_at": rec["created_at"], "expires_at": None,
            }})
        else:
            state["wrong_paths"].append(self.path)
            self._json(404, {"code": "not_found", "message": "Not found.", "hint": ""})

    def do_POST(self):
        parts, _query = self._parts()
        if parts == ["__revoke", "7"]:
            state["revoked"] = True
            self._json(200, {"revoked": True})
            return
        if self.headers.get("Authorization", "") != "Bearer " + TOKEN:
            self._json(401, {"code": "personal_token.invalid", "message": "x", "hint": "y"})
            return
        body = self._body()
        account = self._account(parts)
        if account in (8, 9):
            self._json(403 if account == 8 else 404,
                       {"code": "personal_token.forbidden" if account == 8 else "not_found",
                        "message": "Forbidden." if account == 8 else "Not found.", "hint": ""})
            return
        rest = parts[4:] if account == 7 else []
        if parts == ["api", "v1", "billing", "purchase-requests"]:
            state["personal_purchase_posts"] += 1
            req_id = 900
            self._json(201, {"data": {
                "id": req_id, "status": "pending_approval",
                "configuration": {"os_type": "ubuntu-24-04-lts", "database_type": "mysql", "php_version": "8.4"},
                "approval_url": "http://127.0.0.1/billing/purchase-requests/900",
                "expires_at": (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(days=1)).isoformat(),
                "created_at": now(),
            }})
            return
        if account == 7 and rest == ["billing", "purchase-requests"]:
            state["account_purchase_posts"] += 1
            key = body.get("idempotency_key")
            existing = state["purchases"].get((7, key))
            if existing:
                self._json(200, {"data": {"id": existing["id"]}})
                return
            req_id = state["next_account_id"]
            state["next_account_id"] += 1
            rec = {"id": req_id, "name": body.get("name"), "created_at": now()}
            state["purchases"][(7, key)] = rec
            data = {"id": req_id}
            if body.get("name") == "with-detail":
                data["detail_url"] = "http://127.0.0.1:%d/api/v1/accounts/7/billing/purchase-requests/%d" % (
                    self.server.server_port, req_id,
                )
            self._json(201, {"data": data})
            return
        if account == 7 and rest == ["servers", "81", "restart"]:
            self._json(200, {"data": {"id": 81, "restarted": True}})
            return
        if account == 7 and rest == ["servers", "81", "services", "nginx", "restart"]:
            self._json(200, {"data": {"service": "nginx", "restarted": True}})
            return
        if account == 7 and rest == ["sites", "71", "ssh-keys"]:
            state["link_key_posts"] += 1
            self._json(201, {"data": {"installed": True, "duplicate": False, "name": body.get("name"),
                                      "fingerprint": "SHA256:x", "system_user": body.get("system_user"),
                                      "ploi_ssh_key_id": 55}})
            return
        if account == 7 and rest == ["servers", "81", "ssh-keys"]:
            state["wrong_paths"].append(self.path)
            self._json(404, {"code": "not_found", "message": "Not found.", "hint": ""})
            return
        state["wrong_paths"].append(self.path)
        self._json(404, {"code": "not_found", "message": "Not found.", "hint": ""})

    def do_DELETE(self):
        parts, _query = self._parts()
        if self.headers.get("Authorization", "") != "Bearer " + TOKEN:
            self._json(401, {"code": "personal_token.invalid", "message": "x", "hint": "y"})
            return
        body = self._body()
        state["delete_bodies"].append({"path": self.path, "body": body})
        account = self._account(parts)
        if account != 7:
            self._json(404, {"code": "not_found", "message": "Not found.", "hint": ""})
            return
        rest = parts[4:]
        if rest == ["servers", "82"]:
            if body.get("name") != "shared-b" or body.get("confirmation") != "server-confirmation":
                self._json(409, {"code": "resource.changed", "message": "Changed."})
                return
            self._json(200, {"data": {"id": 82, "deleted": True, "scheduled": False, "pending": False,
                                      "message": "Server deleted."}})
        elif rest == ["sites", "72"]:
            if body.get("domain") != "shared-two.example" or body.get("confirmation") != "site-confirmation":
                self._json(409, {"code": "resource.changed", "message": "Changed."})
                return
            self._json(200, {"data": {"id": 72, "deleted": True}})
        elif rest == ["sites", "71", "databases", "91"]:
            if body.get("name") != "shared_db" or body.get("confirmation") != "db-confirmation":
                self._json(409, {"code": "resource.changed", "message": "Changed."})
                return
            self._json(200, {"data": {"id": 91, "deleted": True}})
        else:
            self._json(404, {"code": "not_found", "message": "Not found.", "hint": ""})

    def log_message(self, *a):
        pass

http.server.HTTPServer(("127.0.0.1", 18992), H).serve_forever()
PY
PORT=$(( (RANDOM % 2000) + 23000 ))
sed -i "s/18992/$PORT/" "$tmpdir/stub.py"
python3 "$tmpdir/stub.py" &
server_pid=$!
for _ in $(seq 1 50); do curl -s -m 2 "http://127.0.0.1:$PORT/__stats" >/dev/null 2>&1 && break; sleep 0.1; done

PANEL="http://127.0.0.1:$PORT"
mkdir -p "$PLAK_HOME" && chmod 700 "$PLAK_HOME"
python3 - "$PLAK_HOME/connection.json" <<PY
import json, sys
json.dump({"panel_url": "$PANEL", "token": "account-test-token",
           "user": {"id": 1, "name": "T", "email": "t@example.test"},
           "saved_at": "2026-01-01T00:00:00+00:00"},
          open(sys.argv[1], "w"))
PY
chmod 600 "$PLAK_HOME/connection.json"
ssh-keygen -t ed25519 -f "$HOME/.ssh/id_test" -N '' -C "test" -q

stats() { curl -fsS "$PANEL/__stats"; }

# --- account discovery is global and stays outside --account ---
./plak.sh panel help | grep -q "panel accounts" || fail "help lacks accounts"
./plak.sh panel accounts --json > "$tmpdir/accounts.json" || fail "accounts"
python3 - "$tmpdir/accounts.json" <<'PY' || fail "accounts json"
import json, sys
items = json.load(open(sys.argv[1]))["data"]
assert items == [
    {"id": 1, "name": "T", "role": "owner", "personal": True},
    {"id": 7, "name": "Agency", "role": "member", "personal": False},
], items
PY
./plak.sh panel accounts > "$tmpdir/accounts.txt" || fail "accounts human"
grep -q "Agency" "$tmpdir/accounts.txt" || fail "accounts human rows"
grep -q "personal" "$tmpdir/accounts.txt" || fail "accounts personal marker"
./plak.sh panel accounts --account 7 2>/dev/null && fail "accounts accepted --account"

# --- list/detail/pagination keep --account ---
./plak.sh panel sites --account 7 --per-page 1 --all --json > "$tmpdir/sites.json" || fail "shared sites"
python3 - "$tmpdir/sites.json" <<'PY' || fail "shared sites json"
import json, sys
items = json.load(open(sys.argv[1]))
assert [s["domain"] for s in items] == ["shared-one.example", "shared-two.example"], items
PY
./plak.sh panel site shared-two.example --account 7 --json > "$tmpdir/site.json" || fail "shared site by name"
grep -q '"id": 72' "$tmpdir/site.json" || fail "shared site detail"
./plak.sh panel servers --account 7 --per-page 1 --all --json > "$tmpdir/servers.json" || fail "shared servers"
python3 - "$tmpdir/servers.json" <<'PY' || fail "shared servers json"
import json, sys
items = json.load(open(sys.argv[1]))
assert [s["name"] for s in items] == ["shared-a", "shared-b"], items
PY
./plak.sh panel server shared-a --account 7 --json > "$tmpdir/server.json" || fail "shared server by name"
grep -q '"id": 81' "$tmpdir/server.json" || fail "shared server detail"
first_stats=$(stats)
python3 - "$first_stats" <<'PY' || fail "shared reads touched personal"
import json, sys
s = json.loads(sys.argv[1])
assert s["personal_site_gets"] == 0, s
assert s["personal_server_gets"] == 0, s
assert s["account_site_gets"] >= 3, s
assert s["account_server_gets"] >= 3, s
PY

# --- server operations and shared deletes stay in the account ---
./plak.sh panel service-list shared-a --account 7 > "$tmpdir/services.txt" || fail "shared service-list"
grep -q nginx "$tmpdir/services.txt" || fail "shared services"
./plak.sh panel service-restart shared-a nginx --account 7 --yes --json > "$tmpdir/service.json" || fail "shared service-restart"
grep -q restarted "$tmpdir/service.json" || fail "shared service-restart output"
./plak.sh panel restart-server shared-a --account 7 --yes --json > "$tmpdir/restart.json" || fail "shared restart"
grep -q '"restarted":true' "$tmpdir/restart.json" || fail "shared restart json"
./plak.sh panel delete-server shared-b --account 7 --yes --json > "$tmpdir/delserver.json" || fail "shared delete-server"
grep -q '"deleted":true' "$tmpdir/delserver.json" || fail "shared delete-server json"
./plak.sh panel delete-site shared-two.example --account 7 --yes --json > "$tmpdir/delsite.json" || fail "shared delete-site"
grep -q '"deleted":true' "$tmpdir/delsite.json" || fail "shared delete-site json"
./plak.sh panel db-del shared-one.example 91 --account 7 --yes --json > "$tmpdir/deldb.json" || fail "shared db-del"
grep -q '"deleted"' "$tmpdir/deldb.json" || fail "shared db-del json"
python3 - "$(stats)" <<'PY' || fail "shared delete bodies"
import json, sys
s = json.loads(sys.argv[1])
paths = {item["path"]: item["body"] for item in s["delete_bodies"]}
assert any(p.endswith("/accounts/7/servers/82") and b.get("confirmation") == "server-confirmation" for p, b in paths.items()), paths
assert any(p.endswith("/accounts/7/sites/72") and b.get("domain") == "shared-two.example" for p, b in paths.items()), paths
assert any(p.endswith("/accounts/7/sites/71/databases/91") and b.get("name") == "shared_db" for p, b in paths.items()), paths
PY

# --- 403/404/unsupported account routes never retry personal ---
before=$(stats)
./plak.sh panel sites --account 8 --json >/dev/null 2>"$tmpdir/forbidden.err" && fail "403 account accepted"
grep -q "did not retry the personal" "$tmpdir/forbidden.err" || fail "403 no-fallback message"
./plak.sh panel sites --account 9 --json >/dev/null 2>"$tmpdir/notfound.err" && fail "404 account accepted"
grep -q "Nothing was retried against the personal" "$tmpdir/notfound.err" || fail "404 no-fallback message"
./plak.sh panel create-server --account 7 --name nope --provider 1 --region 2 --plan 3 >/dev/null 2>"$tmpdir/unsupported.err" && fail "unsupported account create-server accepted"
grep -q "no shared" "$tmpdir/unsupported.err" || fail "unsupported route message"
after=$(stats)
python3 - "$before" "$after" <<'PY' || fail "account failure retried personal"
import json, sys
b = json.loads(sys.argv[1]); a = json.loads(sys.argv[2])
assert a["personal_site_gets"] == b["personal_site_gets"], (b, a)
assert a["personal_server_gets"] == b["personal_server_gets"], (b, a)
assert a["personal_purchase_posts"] == b["personal_purchase_posts"], (b, a)
PY

# --- shared purchase: ID-only receipt, no invented approval URL, no duplicate ---
./plak.sh panel buy-server --account 7 --offer 12 --region 13 --name team-a --json > "$tmpdir/team-a.json" || fail "shared buy"
python3 - "$tmpdir/team-a.json" "$PLAK_HOME/panel-purchases.json" <<'PY' || fail "shared buy json"
import json, sys
data = json.load(open(sys.argv[1]))
assert data["account_id"] == 7, data
assert data["request_id"] == 702, data
assert data["status"] == "pending_approval", data
assert data["approval_url"] is None, data
assert data["detail_url"] is None, data
state = json.load(open(sys.argv[2]))
rec = next(r for r in state["requests"].values() if r.get("request_id") == 702)
assert rec["account_id"] == 7, rec
assert not rec.get("approval_url"), rec
PY
before=$(stats)
./plak.sh panel buy-server --account 7 --offer 12 --region 13 --name team-a --json > "$tmpdir/team-a-again.json" || fail "shared buy resume"
grep -q '"resumed": true' "$tmpdir/team-a-again.json" || fail "shared resume flag"
after=$(stats)
python3 - "$before" "$after" <<'PY' || fail "shared repeat duplicated"
import json, sys
b = json.loads(sys.argv[1]); a = json.loads(sys.argv[2])
assert a["account_purchase_posts"] == b["account_purchase_posts"], (b, a)
assert a["personal_purchase_posts"] == b["personal_purchase_posts"], (b, a)
PY
./plak.sh panel purchase-request 702 --account 7 --json > "$tmpdir/team-a-status.json" || fail "shared purchase status"
grep -q '"status": "pending_approval"' "$tmpdir/team-a-status.json" || fail "shared purchase status json"
./plak.sh panel purchases --account 7 --json > "$tmpdir/team-purchases.json" || fail "shared purchases"
python3 - "$tmpdir/team-purchases.json" <<'PY' || fail "shared purchases scoped"
import json, sys
items = json.load(open(sys.argv[1]))["data"]
assert items and all(item["account_id"] == 7 for item in items), items
assert any(item["name"] == "team-a" for item in items), items
PY

# --- detail_url allows polling, still through the account route ---
./plak.sh panel buy-server --account 7 --offer 12 --region 13 --name with-detail --wait 3 --poll 1 --json > "$tmpdir/detail.json" || fail "shared detail poll"
python3 - "$tmpdir/detail.json" <<'PY' || fail "shared detail poll json"
import json, sys
data = json.load(open(sys.argv[1]))
assert data["status"] == "fulfilled", data
assert data["account_id"] == 7, data
assert data["detail_url"], data
assert data["approval_url"] is None, data
PY
python3 - "$(stats)" <<'PY' || fail "shared polling touched personal"
import json, sys
s = json.loads(sys.argv[1])
assert s["personal_purchase_posts"] == 0, s
PY

# --- personal compatibility and separate idempotency ---
./plak.sh panel buy-server --offer 12 --region 13 --name team-a --json > "$tmpdir/personal.json" || fail "personal buy"
python3 - "$tmpdir/personal.json" "$PLAK_HOME/panel-purchases.json" <<'PY' || fail "personal approval compatibility"
import json, sys
data = json.load(open(sys.argv[1]))
assert data["request_id"] == 900, data
assert data["status"] == "pending_approval", data
assert data["approval_url"].endswith("/billing/purchase-requests/900"), data
assert "account_id" not in data, data
state = json.load(open(sys.argv[2]))
matches = [r for r in state["requests"].values() if r.get("request_id") == 900]
assert len(matches) == 1 and not matches[0].get("account_id"), matches
shared = [r for r in state["requests"].values() if r.get("request_id") == 702]
assert len(shared) == 1 and shared[0].get("account_id") == 7, shared
PY
./plak.sh panel purchases --json > "$tmpdir/personal-purchases.json" || fail "personal purchases"
python3 - "$tmpdir/personal-purchases.json" <<'PY' || fail "personal purchases scoped"
import json, sys
items = json.load(open(sys.argv[1]))["data"]
assert items and all(not item.get("account_id") for item in items), items
PY

# --- shared link saves account_id and revalidates that account ---
./plak.sh panel link shared-one.example mysite --account 7 --system-user plak \
    --key "$HOME/.ssh/id_test" --yes --json > "$tmpdir/link.json" || fail "shared link"
python3 - "$HOME/Plak/Sites/mysite.localhost/.panel-link" <<'PY' || fail "shared link record"
import json, sys
raw = open(sys.argv[1]).read()
rec = json.loads(raw)
assert rec["account_id"] == 7, rec
assert rec["site"] == {"id": 71, "domain": "shared-one.example"}, rec
assert rec["server"] is None, rec
assert "token" not in raw and "account-test-token" not in raw, raw
PY
python3 - "$(stats)" <<'PY' || fail "shared link used server route"
import json, sys
s = json.loads(sys.argv[1])
assert s["link_key_posts"] == 1, s
assert not any("/servers/81/ssh-keys" in path for path in s["wrong_paths"]), s
PY
link_out=$(plak_panel_revalidate_link mysite) || fail "shared link revalidation"
grep -q "shared-one.example" <<<"$link_out" || fail "shared link destination"
before=$(stats)
curl -fsS -X POST "$PANEL/__revoke/7" >/dev/null || fail "revoke fixture"
plak_panel_revalidate_link mysite >/dev/null 2>"$tmpdir/link-revoked.err" && fail "revoked shared link passed"
grep -q "personal account was not tried" "$tmpdir/link-revoked.err" || fail "revoked shared link no-fallback"
after=$(stats)
python3 - "$before" "$after" <<'PY' || fail "revoked shared link retried personal"
import json, sys
b = json.loads(sys.argv[1]); a = json.loads(sys.argv[2])
assert a["personal_site_gets"] == b["personal_site_gets"], (b, a)
PY

echo "panel-account tests passed"

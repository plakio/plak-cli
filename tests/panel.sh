#!/usr/bin/env bash
# CLI-25: plak panel reads own sites/servers, never other accounts' data.
set -euo pipefail
ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT_DIR"
./compile.sh >/dev/null
for f in main shared/connect commands/connect commands/panel commands/panel-domains commands/panel-write; do bash -n "$f"; done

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

fail() { echo "panel test failed: $1" >&2; exit 1; }

# --- not connected ---
./plak.sh panel sites 2>/dev/null && fail "sites without connection"
./plak.sh panel servers 2>/dev/null && fail "servers without connection"

cat > "$tmpdir/stub.py" <<'PY'
import http.server, json, urllib.parse
TOKEN = "panel-test-token"
SITES = [
    {"id": 11, "domain": "a.example", "status": "active", "project": "wordpress",
     "php_version": "8.4", "server_id": 5,
     "server": {"id": 5, "name": "web-1", "status": "active"},
     "created_at": "2026-01-01T00:00:00.000000Z"},
    {"id": 12, "domain": "b.example", "status": "active", "project": "wordpress",
     "php_version": "8.4", "server_id": None, "server": None,
     "created_at": "2026-01-01T00:00:00.000000Z"},
    {"id": 13, "domain": "c.example", "status": "busy", "project": "wordpress",
     "php_version": "8.3", "server_id": 5,
     "server": {"id": 5, "name": "web-1", "status": "active"},
     "created_at": "2026-01-01T00:00:00.000000Z"},
]
SERVERS = [
    {"id": 5, "name": "web-1", "status": "active", "ip": "203.0.113.10",
     "os": "ubuntu-24-04-lts", "type": "server", "php_version": "8.4",
     "sites": [{"id": 11, "domain": "a.example"}, {"id": 13, "domain": "c.example"}],
     "created_at": "2026-01-01T00:00:00.000000Z"},
    {"id": 6, "name": "db-1", "status": "active", "ip": None,
     "os": "ubuntu-24-04-lts", "type": "database-server", "php_version": "8.4",
     "sites": [], "created_at": "2026-01-01T00:00:00.000000Z"},
]
# --- CLI-60 domains fixtures: account 42 personal, 7 shared/member, 8 forbidden ---
ACCOUNTS = [
    {"id": 42, "name": "Personal", "role": "owner", "personal": True},
    {"id": 7, "name": "Shared", "role": "member", "personal": False},
]
CONNECTIONS_42 = [
    {"id": 501, "provider": "cloudflare", "name": "Agencia", "external_account_id": "ext-a",
     "capabilities": ["dns.read", "dns.write"], "status": "active",
     "last_verified_at": "2026-01-01T00:00:00.000000Z", "created_at": "2026-01-01T00:00:00.000000Z"},
    {"id": 502, "provider": "cloudflare", "name": "Agencia ES", "external_account_id": "ext-b",
     "capabilities": ["dns.read"], "status": "active",
     "last_verified_at": None, "created_at": "2026-01-01T00:00:00.000000Z"},
]
ZONES_501 = [
    {"id": "zone-alpha", "name": "alpha.example", "status": "active",
     "nameservers": ["ns1.example.test"], "account_id": "ext-a", "plan": {"id": "free", "name": "Free"},
     "claimed": True, "domain_id": 301},
    {"id": "zone-gamma", "name": "gamma.example", "status": "pending",
     "nameservers": [], "account_id": "ext-a", "plan": None,
     "claimed": False, "domain_id": None},
]
def dom(i, name, status, zone_status, conn, conn_name):
    return {"id": i, "name": name, "status": status, "zone_status": zone_status,
            "provider": "cloudflare", "provider_zone_id": "zone-%d" % i,
            "connection_id": conn, "connection_name": conn_name,
            "nameservers": ["ns1.example.test"], "proxy_new_sites": False,
            "source": "linked", "last_verified_at": "2026-01-01T00:00:00.000000Z",
            "created_at": "2026-01-01T00:00:00.000000Z"}
DOMAINS_42 = [
    dom(301, "alpha.example", "active", "active", 501, "Agencia"),
    dom(302, "beta.example", "pending_delegation", "pending", 502, "Agencia ES"),
    dom(303, "dup.example", "active", "active", 501, "Agencia"),
    dom(304, "dup.example", "active", "active", 502, "Agencia ES"),
]
DOMAINS_7 = [dom(701, "shared.example", "active", "active", 711, None)]
dom_state = {"gets_42": 0, "gets_7": 0, "auth_polls": 0, "auth_bodies": [], "claim_bodies": [],
             "dns_writes": [], "dns_gets": 0, "dns_seq": 0}
def dnsrec(rid, typ, rel, content, ttl=3600, proxied=False, priority=None, data=None, editable=True, reason=None, zone="alpha.example"):
    return {"id": rid, "type": typ, "name": zone if rel == "@" else "%s.%s" % (rel, zone),
            "relative_name": rel, "content": content, "ttl": ttl, "proxied": proxied,
            "priority": priority, "data": data, "editable": editable, "read_only_reason": reason}
RECORDS = {
    301: [
        dnsrec("rec-mx", "MX", "@", "mail.alpha.example", priority=10),
        dnsrec("rec-a", "A", "tienda", "203.0.113.24", ttl=300),
        dnsrec("rec-txt", "TXT", "@", "v=spf1 -all"),
        dnsrec("rec-srv", "SRV", "_sip._tcp", "5 5060 sip.alpha.example",
               data={"priority": 10, "weight": 5, "port": 5060, "target": "sip.alpha.example"}),
        dnsrec("rec-caa", "CAA", "@", '0 issue "letsencrypt.org"',
               data={"flags": 0, "tag": "issue", "value": "letsencrypt.org"}),
        dnsrec("rec-ds", "DS", "@", "12345 8 2 ABCDEF", editable=False, reason="unsupported_type"),
        dnsrec("rec-managed", "A", "managed", "203.0.113.60", editable=False, reason="provider_managed"),
    ],
    302: [],
    701: [],
}
ZONE_NAMES = {301: "alpha.example", 302: "beta.example", 701: "shared.example"}
TLS_STATES = {
    301: {"ssl": "flexible", "min": "1.2", "tls13": False,
          "plan": {"id": "plan-free", "name": "Free Website", "legacy_id": None},
          "universal": {"status": "enabled", "expiration": "2027-05-01T00:00:00.000000Z", "certificate_authority": "google"},
          "hostnames": [
              {"hostname": "tienda.alpha.example", "site_ids": [81], "proxied": True, "status": "covered", "edge_covered": True, "https_via": "edge"},
              {"hostname": "www.alpha.example", "site_ids": [82], "proxied": False, "status": "dns_only", "edge_covered": False, "https_via": "origin"},
              {"hostname": "app.dev.alpha.example", "site_ids": [83], "proxied": True, "status": "not_covered", "edge_covered": False, "https_via": "edge"},
          ]},
    302: {"ssl": "flexible", "min": "1.2", "tls13": False,
          "plan": {"id": "plan-free", "name": "Free Website", "legacy_id": None},
          "universal": {"status": "validating", "expiration": None, "certificate_authority": "google"},
          "hostnames": [
              {"hostname": "beta.example", "site_ids": [84], "proxied": True, "status": "pending", "edge_covered": False, "https_via": "edge"},
          ]},
    701: {"ssl": "full", "min": "1.2", "tls13": False,
          "plan": {"id": "plan-free", "name": "Free Website", "legacy_id": None},
          "universal": {"status": "enabled", "expiration": "2027-05-01T00:00:00.000000Z", "certificate_authority": "google"},
          "hostnames": [
              {"hostname": "shared.example", "site_ids": [85], "proxied": True, "status": "covered", "edge_covered": True, "https_via": "edge"},
          ]},
}
dom_state["tls_writes"] = []
dom_state["reg_posts"] = []
dom_state["req_posts"] = []
dom_state["req_deletes"] = 0
REG_PRICES = {501: ("USD", 1298, 1418, "account-a"), 502: ("EUR", 999, 1199, "account-b"), 711: ("USD", 1298, 1418, "account-shared")}
REQ_STORE = {42: {}, 7: {}}
REQ_BY_KEY = {}
REQ_POSTS = []
REQ_DELETES = 0
REQ_SEQ = [0]
def req_present(rec, full):
    quoted = {"first_year_cents": rec["first"], "renewal_cents": rec["renewal"], "total_cents": rec["total"]}
    base = {"id": rec["id"], "domain_name": rec["domain"], "status": rec["status"],
            "period_years": rec["years"], "auto_renew": rec["auto_renew"], "currency": rec["currency"],
            "quoted": quoted, "connection_name": rec["conn_name"], "connection_id": rec["conn"],
            "created_at": rec["created_at"], "updated_at": rec["updated_at"]}
    if not full:
        return base
    return {**base, "external_account_id": rec["ext"], "approved": rec.get("approved"),
                   "provider_registration_state": rec.get("provider_state"),
                   "provider_registration_id": rec.get("provider_id"),
                   "last_error_code": rec.get("last_error"), "requested_by_user_id": 1,
                   "requested_by_source": "api", "own_request": True}
def req_row(name, conn):
    cur, first, renewal, _ext = REG_PRICES[conn]
    if name == "taken.dev":
        return {"name": name, "registrable": False, "tier": "standard", "reason": "domain_unavailable",
                "currency": cur, "registration_cents": None, "renewal_cents": None, "pricing_available": False}
    if name == "premium.com":
        return {"name": name, "registrable": True, "tier": "premium", "reason": None,
                "currency": cur, "registration_cents": 99900, "renewal_cents": 99900, "pricing_available": True}
    if name == "marca.uk":
        return {"name": name, "registrable": False, "tier": "standard", "reason": "extension_not_supported_via_api",
                "currency": cur, "registration_cents": None, "renewal_cents": None, "pricing_available": False}
    return {"name": name, "registrable": True, "tier": "standard", "reason": None,
            "currency": cur, "registration_cents": first, "renewal_cents": renewal, "pricing_available": True}
def tls_present(did, can_edit=True):
    st = TLS_STATES[did]
    plan = st["plan"]
    tls13_ok = plan.get("legacy_id") is not None and plan["legacy_id"] >= 1
    versions = ["1.0", "1.1", "1.2"] + (["1.3"] if tls13_ok else [])
    affected = [{"site_id": s, "hostname": h["hostname"]} for h in st["hostnames"] for s in h["site_ids"]]
    return {"domain_id": did, "zone_id": "zone-%d" % did, "plan": plan,
            "visitor": {"min_tls_version": st["min"], "tls_1_3": st["tls13"],
                        "supported_min_tls_versions": versions, "tls_1_3_supported": tls13_ok,
                        "universal_ssl": st["universal"], "can_edit": can_edit},
            "origin": {"mode": st["ssl"], "supported_modes": ["off", "flexible", "full", "strict"], "can_edit": can_edit},
            "hostnames": st["hostnames"],
            "scope": {"affected_sites": affected, "other_hosts_possible": True}}
class H(http.server.BaseHTTPRequestHandler):
    def _json(self, code, obj, headers=None):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(body)
    def _auth(self):
        return self.headers.get("Authorization", "") == "Bearer " + TOKEN
    def _paged(self, items, q):
        per = max(1, min(100, int(q.get("per_page", 25))))
        page = max(1, int(q.get("page", 1)))
        total, last = len(items), max(1, -(-len(items) // per))
        return {"current_page": page, "per_page": per, "total": total,
                "last_page": last, "data": items[(page - 1) * per:page * per]}
    def _accounts_route(self, parts, q):
        # Returns True when the request was handled here.
        if parts == ["api", "v1", "accounts"]:
            self._json(200, {"data": ACCOUNTS})
            return True
        if len(parts) < 5 or parts[:3] != ["api", "v1", "accounts"] or not parts[3].isdigit():
            return False
        acct, rest = int(parts[3]), parts[4:]
        if acct == 8 and rest and rest[0] in ("domain-connections", "domains", "domain-requests"):
            self._json(403, {"code": "personal_token.forbidden", "message": "Forbidden", "hint": "y"})
            return True
        if len(rest) == 4 and rest[0] == "domains" and rest[1].isdigit() and rest[2:] == ["dns", "records"]:
            did = int(rest[1])
            items = list(RECORDS.get(did, []))
            dom_state["dns_gets"] += 1
            if q.get("type"):
                items = [r for r in items if r["type"] == q["type"].upper()]
            if q.get("name"):
                items = [r for r in items if r["relative_name"] == q["name"] or r["name"] == q["name"]]
            if q.get("content"):
                items = [r for r in items if q["content"] in str(r.get("content") or "")]
            per = max(1, min(100, int(q.get("per_page", 50))))
            page = max(1, int(q.get("page", 1)))
            total = len(items)
            pages = max(1, -(-total // per))
            self._json(200, {"data": items[(page - 1) * per:page * per],
                             "meta": {"page": page, "per_page": per, "total_count": total, "total_pages": pages}})
            return True
        if rest == ["domain-connections"]:
            if acct == 42:
                self._json(200, {"data": CONNECTIONS_42})
            elif acct == 7:
                self._json(200, {"data": [dict(CONNECTIONS_42[0], id=711, name="Shared CF")]})
            else:
                self._json(200, {"data": []})
            return True
        if len(rest) == 3 and rest[0] == "domain-connections" and rest[1] == "authorizations":
            if acct != 42 or rest[2] != "9001":
                self._json(404, {"code": "not_found", "message": "Authorization not found.", "hint": "y"})
                return True
            dom_state["auth_polls"] += 1
            done = dom_state["auth_polls"] >= 2
            self._json(200, {"data": {"id": 9001, "status": "completed" if done else "pending",
                "connection_count": 2 if done else 0, "connection_ids": [501, 502] if done else [],
                "expires_at": "2030-01-01T00:00:00.000000Z", "failure_code": None}})
            return True
        if rest == ["domain-connections", "501", "zones"] and acct == 42:
            self._json(200, {"data": ZONES_501})
            return True
        if len(rest) == 4 and rest[0] == "domain-connections" and rest[2:] == ["registrar", "search"]:
            cid = int(rest[1]) if rest[1].isdigit() else 0
            if cid not in REG_PRICES:
                self._json(404, {"code": "not_found", "message": "Connection not found.", "hint": "y"})
                return True
            term = q.get("q", "")
            rows = [req_row("%s.com" % term, cid), req_row("%sbello.com" % term, cid)]
            try:
                lim = max(1, min(20, int(q.get("limit", 10))))
            except Exception:
                lim = 10
            self._json(200, {"data": rows[:lim]})
            return True
        if rest == ["domain-requests"]:
            items = list(reversed(list(REQ_STORE.get(acct, {}).values())))
            if q.get("status"):
                items = [r for r in items if r["status"] == q["status"]]
            self._json(200, {"data": [req_present(r, acct == 42) for r in items]})
            return True
        if len(rest) == 2 and rest[0] == "domain-requests":
            rec = REQ_STORE.get(acct, {}).get(rest[1])
            if rec is None:
                self._json(404, {"code": "not_found", "message": "Request not found.", "hint": "y"})
                return True
            if rec["domain"] == "slow.example" and rec["status"] in ("pending_approval", "approved", "registering"):
                rec["polls"] = rec.get("polls", 0) + 1
                if rec["polls"] >= 3:
                    rec["status"] = "registered"
                    rec["approved"] = {"first_year_cents": rec["first"], "renewal_cents": rec["renewal"], "total_cents": rec["total"]}
                    rec["provider_state"] = "registered"
                    rec["provider_id"] = "reg-slow-1"
                elif rec["polls"] == 2:
                    rec["status"] = "registering"
                    rec["approved"] = {"first_year_cents": rec["first"], "renewal_cents": rec["renewal"], "total_cents": rec["total"]}
            self._json(200, {"data": req_present(rec, acct == 42)})
            return True
        if len(rest) == 3 and rest[0] == "domains" and rest[1].isdigit() and rest[2] == "tls":
            did = int(rest[1])
            if did not in TLS_STATES:
                self._json(404, {"code": "not_found", "message": "Domain not found.", "hint": "y"})
            else:
                self._json(200, {"data": tls_present(did, can_edit=(acct == 42))})
            return True
        if rest == ["domains"]:
            if acct == 42:
                dom_state["gets_42"] += 1
                items = DOMAINS_42
            elif acct == 7:
                dom_state["gets_7"] += 1
                items = DOMAINS_7
            else:
                self._json(404, {"code": "not_found", "message": "Account not found.", "hint": "y"})
                return True
            conn = q.get("connection_id", "")
            if conn.isdigit():
                items = [d for d in items if d["connection_id"] == int(conn)]
            self._json(200, self._paged(items, q))
            return True
        if len(rest) == 2 and rest[0] == "domains":
            items = DOMAINS_42 if acct == 42 else DOMAINS_7 if acct == 7 else []
            hit = next((d for d in items if str(d["id"]) == rest[1]), None)
            if hit is None:
                self._json(404, {"code": "not_found", "message": "Domain not found.", "hint": "y"})
            else:
                self._json(200, {"data": hit})
            return True
        return False
    def do_POST(self):
        if not self._auth():
            self._json(401, {"code": "personal_token.invalid", "message": "x", "hint": "y"})
            return
        length = int(self.headers.get("Content-Length", 0))
        raw = self.rfile.read(length) if length else b"{}"
        try:
            body = json.loads(raw or b"{}")
        except Exception:
            body = {}
        parts = urllib.parse.urlsplit(self.path).path.strip("/").split("/")
        if len(parts) >= 5 and parts[:3] == ["api", "v1", "accounts"] and parts[3].isdigit():
            acct, rest = int(parts[3]), parts[4:]
            if acct == 8 and rest and rest[0] in ("domain-connections", "domains", "domain-requests"):
                self._json(403, {"code": "personal_token.forbidden", "message": "Forbidden", "hint": "y"})
                return
            if len(rest) == 4 and rest[0] == "domains" and rest[1].isdigit() and rest[2:] == ["dns", "records"] and acct == 42:
                did = int(rest[1])
                path_only = urllib.parse.urlsplit(self.path).path
                dom_state["dns_writes"].append({"method": "POST", "path": path_only, "body": body})
                if body.get("name") == "_limited":
                    self._json(429, {"code": "domain.provider_rate_limited", "message": "Rate limited.", "retryable": True}, {"Retry-After": "7"})
                    return
                content = body.get("content")
                if body.get("type") == "NS" or (isinstance(content, str) and content.startswith("192.168.")):
                    field = "type" if body.get("type") == "NS" else "content"
                    self._json(422, {"code": "domain.dns_record_invalid", "message": "The DNS record is not valid.", "retryable": False,
                                     "errors": {field: ["Invalid."]}})
                    return
                dom_state["dns_seq"] += 1
                rel = body.get("name") or "@"
                proxied = bool(body.get("proxied"))
                data = body.get("data") if isinstance(body.get("data"), dict) else None
                rtype = str(body.get("type") or "").upper()
                if rtype == "CAA" and data:
                    content = '%s %s "%s"' % (data.get("flags", 0), data.get("tag", ""), data.get("value", ""))
                if rtype == "SRV" and data:
                    content = "%s %s %s" % (data.get("weight", ""), data.get("port", ""), data.get("target", ""))
                if rtype == "SRV" and not data and body.get("target"):
                    data = {"priority": int(body.get("priority") or 10), "weight": int(body.get("weight") or 0),
                            "port": int(body.get("port") or 0), "target": body.get("target")}
                    content = "%s %s %s" % (data["weight"], data["port"], data["target"])
                priority = body.get("priority", (data or {}).get("priority"))
                rec = dnsrec("rec-new-%d" % dom_state["dns_seq"], rtype, rel, content,
                             ttl=1 if proxied else int(body.get("ttl") or 1), proxied=proxied,
                             priority=priority, data=data, zone=ZONE_NAMES.get(did, "alpha.example"))
                RECORDS.setdefault(did, []).append(rec)
                if content == "203.0.113.99":
                    self._json(502, {"code": "domain.dns_write_uncertain", "message": "Not confirmed.", "retryable": True})
                    return
                self._json(201, {"data": rec})
                return
            if rest == ["domain-connections", "authorizations"] and acct == 42:
                dom_state["auth_bodies"].append(body)
                dom_state["auth_polls"] = 0
                self._json(201, {"data": {"id": 9001,
                    "authorize_url": "https://dash.example.test/oauth2/auth?state=test",
                    "expires_at": "2030-01-01T00:00:00.000000Z"}})
                return
            if len(rest) == 4 and rest[0] == "domain-connections" and rest[2:] == ["registrar", "check"] and acct in (42, 7):
                cid = int(rest[1]) if rest[1].isdigit() else 0
                dom_state["reg_posts"].append({"path": urllib.parse.urlsplit(self.path).path, "body": body})
                if cid not in REG_PRICES:
                    self._json(404, {"code": "not_found", "message": "Connection not found.", "hint": "y"})
                    return
                rows = [req_row(str(n).lower(), cid) for n in (body.get("domains") or [])]
                self._json(200, {"data": rows})
                return
            if len(rest) == 4 and rest[0] == "domain-connections" and rest[2:] == ["registrar", "quotes"] and acct in (42, 7):
                cid = int(rest[1]) if rest[1].isdigit() else 0
                dom_state["reg_posts"].append({"path": urllib.parse.urlsplit(self.path).path, "body": body})
                if cid not in REG_PRICES:
                    self._json(404, {"code": "not_found", "message": "Connection not found.", "hint": "y"})
                    return
                dname = str(body.get("domain") or "").lower()
                row = req_row(dname, cid)
                if row["tier"] == "premium":
                    self._json(422, {"code": "domain.registrar_premium_unsupported", "message": "Premium is not supported.", "retryable": False})
                    return
                if not row["registrable"]:
                    code = "domain.registrar_extension_unsupported" if row.get("reason") == "extension_not_supported_via_api" else "domain.registrar_unavailable"
                    self._json(422, {"code": code, "message": "Not available.", "retryable": False})
                    return
                years = int(body.get("years") or 1)
                self._json(200, {"data": {"domain_name": dname, "currency": row["currency"], "period_years": years,
                    "first_year_cents": row["registration_cents"], "renewal_cents": row["renewal_cents"],
                    "total_cents": row["registration_cents"] + row["renewal_cents"] * (years - 1),
                    "registrable": True, "tier": row["tier"], "expires_at": "2030-01-01T00:15:00.000000Z"}})
                return
            if rest == ["domain-requests"] and acct in (42, 7):
                dom_state["req_posts"].append({"path": urllib.parse.urlsplit(self.path).path, "body": body, "acct": acct})
                key = str(body.get("idempotency_key") or "")
                conn = int(body.get("connection_id") or 0)
                dname = str(body.get("domain") or "").lower()
                years = int(body.get("years") or 1)
                auto = bool(body.get("auto_renew"))
                terms = (conn, dname, years, auto)
                existing_uuid = REQ_BY_KEY.get((acct, key))
                if existing_uuid:
                    rec = REQ_STORE[acct][existing_uuid]
                    if rec["terms"] != terms:
                        self._json(409, {"code": "domain.request_conflict", "message": "Key already used with different details.", "retryable": False})
                    else:
                        self._json(200, {"data": req_present(rec, acct == 42)})
                    return
                if conn not in REG_PRICES:
                    self._json(404, {"code": "not_found", "message": "Connection not found.", "hint": "y"})
                    return
                row = req_row(dname, conn)
                if row["tier"] == "premium":
                    self._json(422, {"code": "domain.registrar_premium_unsupported", "message": "Premium is not supported.", "retryable": False})
                    return
                if not row["registrable"]:
                    self._json(422, {"code": "domain.registrar_unavailable", "message": "Not available.", "retryable": False})
                    return
                for rec in REQ_STORE.get(acct, {}).values():
                    if rec["conn"] == conn and rec["domain"] == dname and rec["status"] in ("pending_approval", "approved", "registering"):
                        self._json(409, {"code": "domain.request_already_active", "message": "Already active.", "retryable": False})
                        return
                cur, first, renewal, ext = REG_PRICES[conn]
                REQ_SEQ[0] += 1
                uuid = "00000000-0000-4000-8000-%012d" % REQ_SEQ[0]
                status = "pending_approval"
                if dname == "manual.example":
                    status = "manual_review"
                elif dname == "failed.example":
                    status = "failed"
                rec = {"id": uuid, "domain": dname, "status": status, "years": years, "auto_renew": auto,
                       "currency": cur, "first": first, "renewal": renewal, "total": first + renewal * (years - 1),
                       "conn": conn, "conn_name": "Agencia" if conn == 501 else "Agencia ES" if conn == 502 else "Shared CF",
                       "ext": ext, "terms": terms, "created_at": "2026-01-01T00:00:00.000000Z",
                       "updated_at": "2026-01-01T00:00:00.000000Z", "polls": 0,
                       "last_error": "provider_error" if status == "failed" else None}
                REQ_STORE.setdefault(acct, {})[uuid] = rec
                REQ_BY_KEY[(acct, key)] = uuid
                if dname == "timeout.example" and not rec.get("dropped"):
                    rec["dropped"] = True
                    self.connection.close()
                    return
                self._json(201, {"data": req_present(rec, acct == 42)})
                return
            if rest == ["domains"] and acct == 42:
                dom_state["claim_bodies"].append(body)
                if body.get("zone_id") == "zone-foreign":
                    self._json(409, {"code": "domain.already_managed",
                                     "message": "This zone is already managed by another account."})
                    return
                created = dom(305, "gamma.example", "pending_delegation", "pending",
                              int(body.get("connection_id") or 501), "Agencia")
                created["provider_zone_id"] = body.get("zone_id") or "zone-gamma"
                self._json(201, {"data": created})
                return
        self._json(404, {"code": "not_found", "message": "x", "hint": "y"})
    def _dns_write_route(self, method):
        if not self._auth():
            self._json(401, {"code": "personal_token.invalid", "message": "x", "hint": "y"})
            return
        length = int(self.headers.get("Content-Length", 0))
        raw = self.rfile.read(length) if length else b"{}"
        try:
            body = json.loads(raw or b"{}")
        except Exception:
            body = {}
        path_only = urllib.parse.urlsplit(self.path).path
        parts = path_only.strip("/").split("/")
        dom_state["dns_writes"].append({"method": method, "path": path_only, "body": body})
        if len(parts) < 5 or parts[:3] != ["api", "v1", "accounts"] or not parts[3].isdigit():
            self._json(404, {"code": "not_found", "message": "x", "hint": "y"})
            return
        acct, rest = int(parts[3]), parts[4:]
        if acct == 8:
            self._json(403, {"code": "personal_token.forbidden", "message": "Forbidden", "hint": "y"})
            return
        if acct != 42 or len(rest) != 5 or rest[0] != "domains" or not rest[1].isdigit() or rest[2:4] != ["dns", "records"]:
            self._json(404, {"code": "not_found", "message": "x", "hint": "y"})
            return
        did, rid = int(rest[1]), rest[4]
        rec = next((r for r in RECORDS.get(did, []) if r["id"] == rid), None)
        if rec is None:
            self._json(404, {"code": "domain.dns_record_not_found", "message": "Not found.", "retryable": False})
            return
        if not rec["editable"]:
            self._json(422, {"code": "domain.dns_record_read_only", "message": "Read only.", "retryable": False})
            return
        expected = body.get("expected") if isinstance(body.get("expected"), dict) else None
        if expected and ((expected.get("id") is not None and str(expected.get("id")) != rid)
                         or (expected.get("content") is not None and str(expected.get("content")) != str(rec.get("content")))):
            self._json(409, {"code": "domain.dns_record_conflict", "message": "Changed since read.", "retryable": False, "current": rec})
            return
        if method == "DELETE":
            RECORDS[did] = [r for r in RECORDS[did] if r["id"] != rid]
            self._json(200, {"data": {"id": rid, "deleted": True}})
            return
        for key in ("type", "content", "ttl", "proxied", "priority", "data"):
            if key in body:
                rec[key] = body[key]
        if "name" in body:
            rec["relative_name"] = body["name"]
            rec["name"] = ZONE_NAMES.get(did, "alpha.example") if body["name"] == "@" else "%s.%s" % (body["name"], ZONE_NAMES.get(did, "alpha.example"))
        if rec.get("proxied"):
            rec["ttl"] = 1
        self._json(200, {"data": rec})
    def _tls_route(self):
        if not self._auth():
            self._json(401, {"code": "personal_token.invalid", "message": "x", "hint": "y"})
            return
        length = int(self.headers.get("Content-Length", 0))
        raw = self.rfile.read(length) if length else b"{}"
        try:
            body = json.loads(raw or b"{}")
        except Exception:
            body = {}
        path_only = urllib.parse.urlsplit(self.path).path
        parts = path_only.strip("/").split("/")
        acct = int(parts[3]) if len(parts) >= 4 and parts[3].isdigit() else 0
        did = int(parts[5]) if len(parts) >= 6 and parts[5].isdigit() else 0
        dom_state["tls_writes"].append({"path": path_only, "body": body})
        if acct == 8:
            self._json(403, {"code": "personal_token.forbidden", "message": "Forbidden", "hint": "y"})
            return
        if acct != 42 or did not in TLS_STATES:
            self._json(404, {"code": "not_found", "message": "Domain not found.", "hint": "y"})
            return
        st = TLS_STATES[did]
        if body.get("min_tls_version") == "1.3":
            self._json(422, {"code": "domain.tls_setting_unavailable", "message": "Unavailable.", "retryable": False,
                             "errors": {"min_tls_version": ["Not on this plan."]}})
            return
        if body.get("tls_1_3") is True:
            self._json(422, {"code": "domain.tls_setting_unavailable", "message": "Unavailable.", "retryable": False,
                             "errors": {"tls_1_3": ["Not on this plan."]}})
            return
        if body.get("origin_mode") is not None and body.get("origin_mode") not in ("off", "flexible", "full", "strict"):
            self._json(422, {"code": "domain.tls_invalid", "message": "Invalid.", "retryable": False,
                             "errors": {"origin_mode": ["Must be off/flexible/full/strict."]}})
            return
        if "min_tls_version" in body:
            st["min"] = body["min_tls_version"]
        if "tls_1_3" in body:
            st["tls13"] = bool(body["tls_1_3"])
        if "origin_mode" in body:
            st["ssl"] = body["origin_mode"]
        if did == 302:
            self._json(502, {"code": "domain.tls_write_uncertain", "message": "Could not confirm.", "retryable": True,
                             "current": tls_present(did)})
            return
        self._json(200, {"data": tls_present(did)})
    def do_PATCH(self):
        if urllib.parse.urlsplit(self.path).path.endswith("/tls"):
            self._tls_route()
            return
        self._dns_write_route("PATCH")
    def do_DELETE(self):
        path_only = urllib.parse.urlsplit(self.path).path
        parts = path_only.strip("/").split("/")
        if len(parts) == 6 and parts[:3] == ["api", "v1", "accounts"] and parts[4] == "domain-requests":
            if not self._auth():
                self._json(401, {"code": "personal_token.invalid", "message": "x", "hint": "y"})
                return
            length = int(self.headers.get("Content-Length", 0))
            if length:
                self.rfile.read(length)
            acct = int(parts[3]) if parts[3].isdigit() else 0
            uuid = parts[5]
            if acct == 8:
                self._json(403, {"code": "personal_token.forbidden", "message": "Forbidden", "hint": "y"})
                return
            rec = REQ_STORE.get(acct, {}).get(uuid)
            if rec is None:
                self._json(404, {"code": "not_found", "message": "Request not found.", "hint": "y"})
                return
            dom_state["req_deletes"] += 1
            if rec["status"] != "pending_approval":
                self._json(409, {"code": "domain.request_not_withdrawable", "message": "Not withdrawable.", "retryable": False})
                return
            rec["status"] = "withdrawn"
            self._json(200, {"data": req_present(rec, acct == 42)})
            return
        self._dns_write_route("DELETE")
    def do_GET(self):
        if self.path == "/__stats":
            self._json(200, dom_state)
            return
        if not self._auth():
            self._json(401, {"code": "personal_token.invalid", "message": "x", "hint": "y"})
            return
        url = urllib.parse.urlsplit(self.path)
        q = dict(urllib.parse.parse_qsl(url.query))
        parts = url.path.strip("/").split("/")
        if self._accounts_route(parts, q):
            return
        # /api/v1/<kind>[/<id>]
        if len(parts) == 3 and parts[0] == "api" and parts[1] == "v1":
            kind, items = parts[2], None
            items = SITES if kind == "sites" else SERVERS if kind == "servers" else None
            if items is None:
                self._json(404, {"code": "not_found", "message": "x", "hint": "y"})
                return
            per = max(1, min(100, int(q.get("per_page", 25))))
            page = max(1, int(q.get("page", 1)))
            total, last = len(items), max(1, -(-len(items) // per))
            self._json(200, {"current_page": page, "per_page": per, "total": total,
                             "last_page": last, "data": items[(page - 1) * per:page * per]})
            return
        if len(parts) == 4 and parts[0] == "api" and parts[1] == "v1":
            kind, rid = parts[2], parts[3]
            items = SITES if kind == "sites" else SERVERS if kind == "servers" else None
            if items is None:
                self._json(404, {"code": "not_found", "message": "x", "hint": "y"})
                return
            hit = next((i for i in items if str(i["id"]) == rid), None)
            if hit is None:
                self._json(404, {"code": "not_found", "message": "x", "hint": "y"})
                return
            self._json(200, {"data": hit})
            return
        self._json(404, {"code": "not_found", "message": "x", "hint": "y"})
    def log_message(self, *a):
        pass
http.server.HTTPServer(("127.0.0.1", 18994), H).serve_forever()
PY
python3 "$tmpdir/stub.py" &
server_pid=$!
for _ in $(seq 1 50); do
    curl -s -m 2 http://127.0.0.1:18994/api/v1/sites >/dev/null 2>&1 && break
    sleep 0.1
done

PANEL="http://127.0.0.1:18994"
mkdir -p "$PLAK_HOME"
chmod 700 "$PLAK_HOME"
python3 - "$PLAK_HOME/connection.json" <<PY
import json
json.dump({"panel_url": "$PANEL", "token": "panel-test-token",
           "user": {"id": 1, "name": "T", "email": "t@example.test"},
           "saved_at": "2026-01-01T00:00:00+00:00"},
          open("$PLAK_HOME/connection.json", "w"))
PY
chmod 600 "$PLAK_HOME/connection.json"

# --- list + pagination hint ---
./plak.sh panel sites --per-page 2 > "$tmpdir/sites.txt" || fail "sites list"
grep -q "a.example" "$tmpdir/sites.txt" || fail "sites rows"
grep -q -- "--all" "$tmpdir/sites.txt" || fail "pagination hint"

# --- --all walks every page, JSON carries no secret ---
./plak.sh panel sites --all --json > "$tmpdir/all.json" || fail "sites all"
python3 - "$tmpdir/all.json" <<'PY' || fail "all json"
import json, sys
d = json.load(open(sys.argv[1]))
assert [s["domain"] for s in d] == ["a.example", "b.example", "c.example"], d
assert "panel-test-token" not in open(sys.argv[1]).read()
PY

# --- selection by id, domain, and misses ---
./plak.sh panel site 12 > "$tmpdir/one.txt" || fail "site by id"
grep -q "b.example" "$tmpdir/one.txt" || fail "site id row"
./plak.sh panel site c.example --json > "$tmpdir/c.json" || fail "site by domain"
grep -q '"domain": "c.example"' "$tmpdir/c.json" || fail "domain json"
./plak.sh panel site 999 2>/dev/null && fail "foreign id accepted"
./plak.sh panel site nope.example 2>/dev/null && fail "foreign domain accepted"

# --- servers ---
./plak.sh panel servers --all > "$tmpdir/servers.txt" || fail "servers"
grep -q "web-1" "$tmpdir/servers.txt" || fail "servers rows"
grep -q "db-1" "$tmpdir/servers.txt" || fail "servers second page walked"
./plak.sh panel server web-1 --json > "$tmpdir/srv.json" || fail "server by name"
grep -q '"ip": "203.0.113.10"' "$tmpdir/srv.json" || fail "server json"

# --- domains (CLI-60): account auto-resolution, connections, zones, inventory ---
dom_stats() { curl -fsS "$PANEL/__stats"; }

# connections: personal account (42) auto-resolved, similar aliases listed by id
./plak.sh panel domains connections > "$tmpdir/dom-conn.txt" || fail "domains connections"
grep -q "Agencia" "$tmpdir/dom-conn.txt" || fail "connections alias A"
grep -q "Agencia ES" "$tmpdir/dom-conn.txt" || fail "connections alias B"
./plak.sh panel domains connections --json > "$tmpdir/dom-conn.json" || fail "connections json"
python3 - "$tmpdir/dom-conn.json" <<'PY' || fail "connections json shape"
import json, sys
d = json.load(open(sys.argv[1]))
assert [c["id"] for c in d["data"]] == [501, 502], d
assert "panel-test-token" not in open(sys.argv[1]).read()
PY

# connect: polling reaches completed; capabilities body recorded by the stub
./plak.sh panel domains connect --no-open --wait 5 --poll 1 > "$tmpdir/dom-authed.txt" || fail "domains connect poll"
grep -q "completed" "$tmpdir/dom-authed.txt" || fail "connect completed"
./plak.sh panel domains connect --capability dns.read --capability dns.write --no-open --wait 0 --json > "$tmpdir/dom-connect.json" || fail "connect wait 0"
python3 - "$tmpdir/dom-connect.json" <<'PY' || fail "connect json"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["authorization_id"] == 9001 and r["status"] == "pending", r
assert r["account_id"] == 42, r
assert r["authorize_url"].startswith("https://dash.example.test/"), r
assert "panel-test-token" not in open(sys.argv[1]).read()
PY
dom_stats > "$tmpdir/dom-stats.json" || fail "stats"
python3 - "$tmpdir/dom-stats.json" <<'PY' || fail "connect capabilities sent"
import json, sys
s = json.load(open(sys.argv[1]))
assert s["auth_bodies"][-1] == {"capabilities": ["dns.read", "dns.write"]}, s
PY
./plak.sh panel domains connect --capabilities "dns.read, dns.write" --no-open --wait 0 >/dev/null || fail "comma capabilities"
dom_stats > "$tmpdir/dom-stats-cap.json" || fail "stats cap"
python3 - "$tmpdir/dom-stats-cap.json" <<'PY' || fail "comma capabilities sent"
import json, sys
s = json.load(open(sys.argv[1]))
assert s["auth_bodies"][-1] == {"capabilities": ["dns.read", "dns.write"]}, s
PY
./plak.sh panel domains connect --capability bogus --no-open --wait 0 2>"$tmpdir/dom-badcap.txt" >/dev/null && fail "bogus capability accepted"
grep -q "Unknown --capability" "$tmpdir/dom-badcap.txt" || fail "capability hint"

# authorization status can be polled on its own
./plak.sh panel domains authorization 9001 --wait 5 --poll 1 --json > "$tmpdir/dom-authz.json" || fail "authorization poll"
python3 - "$tmpdir/dom-authz.json" <<'PY' || fail "authorization json"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["status"] == "completed" and r["connection_ids"] == [501, 502], r
PY
./plak.sh panel domains authorization 9999 2>"$tmpdir/dom-authz404.txt" >/dev/null && fail "foreign authorization accepted"
grep -qi "not found" "$tmpdir/dom-authz404.txt" || fail "authorization 404 hint"

# zones: claimed state rendered; selecting a connection by alias name is refused
./plak.sh panel domains zones --connection 501 > "$tmpdir/dom-zones.txt" || fail "zones"
grep -q "alpha.example" "$tmpdir/dom-zones.txt" || fail "zone rows"
grep -q "domain #301" "$tmpdir/dom-zones.txt" || fail "zone claimed"
./plak.sh panel domains zones --connection Agencia 2>"$tmpdir/dom-zones-alias.txt" >/dev/null && fail "alias selected as connection"
grep -q "numeric connection id" "$tmpdir/dom-zones-alias.txt" || fail "alias hint"

# list: pagination hint, --all walk, connection filter, delegation status
./plak.sh panel domains list --per-page 2 > "$tmpdir/dom-list.txt" || fail "domains list"
grep -q "alpha.example" "$tmpdir/dom-list.txt" || fail "list rows"
grep -q -- "--all" "$tmpdir/dom-list.txt" || fail "list pagination hint"
./plak.sh panel domains list --all --json > "$tmpdir/dom-all.json" || fail "domains list all"
python3 - "$tmpdir/dom-all.json" <<'PY' || fail "list all json"
import json, sys
items = json.load(open(sys.argv[1]))
assert [d["name"] for d in items] == ["alpha.example", "beta.example", "dup.example", "dup.example"], items
PY
./plak.sh panel domains list --connection 502 --all --json > "$tmpdir/dom-filt.json" || fail "domains filtered list"
python3 - "$tmpdir/dom-filt.json" <<'PY' || fail "filtered list json"
import json, sys
items = json.load(open(sys.argv[1]))
assert [d["name"] for d in items] == ["beta.example", "dup.example"], items
assert all(d["connection_id"] == 502 for d in items), items
PY
./plak.sh panel domains list --connection Agencia 2>/dev/null && fail "alias filter accepted in list"

# show: by id, by exact name, ambiguous names and misses
./plak.sh panel domains show 301 --json > "$tmpdir/dom-301.json" || fail "domain show by id"
grep -q '"name": "alpha.example"' "$tmpdir/dom-301.json" || fail "show id json"
./plak.sh panel domains show beta.example > "$tmpdir/dom-beta.txt" || fail "domain show by name"
grep -q "pending_delegation" "$tmpdir/dom-beta.txt" || fail "show delegation status"
./plak.sh panel domains show dup.example 2>"$tmpdir/dom-dup.txt" >/dev/null && fail "ambiguous name accepted"
grep -q "ambiguous" "$tmpdir/dom-dup.txt" || fail "ambiguous hint"
./plak.sh panel domains show missing.example 2>/dev/null && fail "missing domain accepted"

# add: explicit incorporation by zone id and by name; foreign zone is a hard 409
./plak.sh panel domains add --connection 501 --zone zone-gamma --json > "$tmpdir/dom-add.json" || fail "domains add by zone"
python3 - "$tmpdir/dom-add.json" <<'PY' || fail "add json"
import json, sys
d = json.load(open(sys.argv[1]))["data"]
assert d["id"] == 305 and d["name"] == "gamma.example", d
PY
./plak.sh panel domains add --connection 501 --name gamma.example >/dev/null || fail "domains add by name"
dom_stats > "$tmpdir/dom-stats2.json" || fail "stats2"
python3 - "$tmpdir/dom-stats2.json" <<'PY' || fail "claim bodies"
import json, sys
s = json.load(open(sys.argv[1]))
assert s["claim_bodies"][-2] == {"connection_id": 501, "zone_id": "zone-gamma"}, s
assert s["claim_bodies"][-1] == {"connection_id": 501, "name": "gamma.example"}, s
PY
./plak.sh panel domains add --connection 501 --zone zone-foreign 2>"$tmpdir/dom-foreign.txt" >/dev/null && fail "foreign zone claimed"
grep -q "already managed by another account" "$tmpdir/dom-foreign.txt" || fail "foreign zone hint"
./plak.sh panel domains add --connection 501 2>/dev/null && fail "add without target accepted"

# --- zone DNS records (CLI-61): list, CRUD, expected snapshots, uncertain writes ---
dns_writes_count() { dom_stats | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["dns_writes"]))'; }

./plak.sh panel domains dns list 301 --per-page 3 > "$tmpdir/dns-page.txt" || fail "dns list"
grep -q "rec-mx" "$tmpdir/dns-page.txt" || fail "dns list rows"
grep -q "page 1 of 3" "$tmpdir/dns-page.txt" || fail "dns list pagination hint"
./plak.sh panel domains dns list alpha.example --all > "$tmpdir/dns-all.txt" || fail "dns list all"
grep -q "rec-ds" "$tmpdir/dns-all.txt" || fail "dns list read-only row"
grep -q "unsupported_type" "$tmpdir/dns-all.txt" || fail "dns read-only reason"
grep -q "provider_managed" "$tmpdir/dns-all.txt" || fail "dns provider-managed reason"
./plak.sh panel domains dns list 301 --per-page 3 --json > "$tmpdir/dns-page.json" || fail "dns list json"
python3 - "$tmpdir/dns-page.json" <<'PY' || fail "dns list meta"
import json, sys
d = json.load(open(sys.argv[1]))
assert d["meta"] == {"page": 1, "per_page": 3, "total_count": 7, "total_pages": 3}, d["meta"]
assert d["data"][0]["id"] == "rec-mx" and d["data"][0]["priority"] == 10, d["data"][0]
PY
./plak.sh panel domains dns list 301 --type SRV --json > "$tmpdir/dns-srv.json" || fail "dns list filter"
python3 - "$tmpdir/dns-srv.json" <<'PY' || fail "dns srv filter json"
import json, sys
d = json.load(open(sys.argv[1]))
assert len(d["data"]) == 1 and d["data"][0]["data"]["port"] == 5060, d
PY

./plak.sh panel domains dns add 301 --type A --name tienda2 --content 203.0.113.24 --ttl 300 --json > "$tmpdir/dns-add-a.json" || fail "dns add A"
python3 - "$tmpdir/dns-add-a.json" <<'PY' || fail "dns add A json"
import json, sys
r = json.load(open(sys.argv[1]))["data"]
assert r["type"] == "A" and r["relative_name"] == "tienda2" and r["ttl"] == 300, r
PY
./plak.sh panel domains dns add 301 --type MX --name @ --content mail.alpha.example --priority 20 --json > "$tmpdir/dns-add-mx.json" || fail "dns add MX"
python3 - "$tmpdir/dns-add-mx.json" <<'PY' || fail "dns add MX json"
import json, sys
r = json.load(open(sys.argv[1]))["data"]
assert r["priority"] == 20 and r["relative_name"] == "@", r
PY
./plak.sh panel domains dns add 301 --type SRV --name _sip2._tcp --weight 5 --port 5061 --target sip.alpha.example --json > "$tmpdir/dns-add-srv.json" || fail "dns add SRV"
python3 - "$tmpdir/dns-add-srv.json" <<'PY' || fail "dns add SRV json"
import json, sys
r = json.load(open(sys.argv[1]))["data"]
assert r["data"]["port"] == 5061 and r["data"]["target"] == "sip.alpha.example", r
PY
./plak.sh panel domains dns add 301 --type CAA --name @ --data '{"flags":0,"tag":"issue","value":"letsencrypt.org"}' --json > "$tmpdir/dns-add-caa.json" || fail "dns add CAA"
python3 - "$tmpdir/dns-add-caa.json" <<'PY' || fail "dns add CAA json"
import json, sys
r = json.load(open(sys.argv[1]))["data"]
assert r["data"]["tag"] == "issue", r
PY
dom_stats > "$tmpdir/dns-stats.json" || fail "dns stats"
python3 - "$tmpdir/dns-stats.json" <<'PY' || fail "dns add path/body recorded"
import json, sys
s = json.load(open(sys.argv[1]))
writes = [w for w in s["dns_writes"] if w["method"] == "POST"]
assert writes and writes[-4]["path"] == "/api/v1/accounts/42/domains/301/dns/records", writes
assert writes[-4]["body"] == {"type": "A", "name": "tienda2", "content": "203.0.113.24", "ttl": 300}, writes[-4]
PY

dns_before=$(dns_writes_count)
./plak.sh panel domains dns add 301 --type NS --name delegado --content ns1.example.test 2>/dev/null && fail "unsupported type accepted"
./plak.sh panel domains dns add 301 --type MX --name @ --content mail.alpha.example --proxy 2>/dev/null && fail "proxied MX accepted"
./plak.sh panel domains dns add 301 --type A --name x --content 203.0.113.24 --ttl 30 2>/dev/null && fail "bad ttl accepted"
[ "$(dns_writes_count)" = "$dns_before" ] || fail "client validation wrote to the panel"
./plak.sh panel domains dns add 301 --type A --name privado --content 192.168.1.10 2>"$tmpdir/dns-priv.txt" >/dev/null && fail "private IP accepted"
grep -q "content:" "$tmpdir/dns-priv.txt" || fail "422 field errors shown"

# uncertain write: panel applied it but could not confirm; CLI must report, not blind-retry
dns_before=$(dns_writes_count)
./plak.sh panel domains dns add 301 --type A --name nuevo --content 203.0.113.99 2>"$tmpdir/dns-uncertain.txt" >/dev/null && fail "uncertain write reported as success"
grep -qi "uncertain" "$tmpdir/dns-uncertain.txt" || fail "uncertain guidance"
grep -qi "re-read" "$tmpdir/dns-uncertain.txt" || fail "uncertain re-read guidance"
[ $(( $(dns_writes_count) - dns_before )) = "1" ] || fail "uncertain write repeated"
./plak.sh panel domains dns list 301 --type A --json > "$tmpdir/dns-after-uncertain.json" || fail "dns list after uncertain"
python3 - "$tmpdir/dns-after-uncertain.json" <<'PY' || fail "uncertain record visible on re-read"
import json, sys
d = json.load(open(sys.argv[1]))
assert any(r["content"] == "203.0.113.99" for r in d["data"]), d
PY

# provider rate limit on write
./plak.sh panel domains dns add 301 --type TXT --name _limited --content hello 2>"$tmpdir/dns-429.txt" >/dev/null && fail "rate-limited write accepted"
grep -q "Rate limited" "$tmpdir/dns-429.txt" || fail "429 guidance"

# update with expected snapshot: matching succeeds, stale fails 409 with current shown, no auto-retry
./plak.sh panel domains dns update 301 rec-a --content 203.0.113.25 --expected-json '{"content":"203.0.113.24"}' --json > "$tmpdir/dns-upd.json" || fail "dns update expected match"
python3 - "$tmpdir/dns-upd.json" <<'PY' || fail "dns update json"
import json, sys
r = json.load(open(sys.argv[1]))["data"]
assert r["content"] == "203.0.113.25", r
PY
dns_before=$(dns_writes_count)
./plak.sh panel domains dns update alpha.example rec-a --content 203.0.113.26 --expected-json '{"content":"203.0.113.24"}' 2>"$tmpdir/dns-conflict.txt" >/dev/null && fail "stale update accepted"
grep -q "changed since you read it" "$tmpdir/dns-conflict.txt" || fail "conflict guidance"
grep -q "203.0.113.25" "$tmpdir/dns-conflict.txt" || fail "conflict shows current"
[ $(( $(dns_writes_count) - dns_before )) = "1" ] || fail "conflicting update retried automatically"

# read-only and missing records are refused before any write
dns_before=$(dns_writes_count)
./plak.sh panel domains dns update 301 rec-ds --content x 2>"$tmpdir/dns-ro.txt" >/dev/null && fail "read-only record updated"
grep -qi "read-only" "$tmpdir/dns-ro.txt" || fail "read-only guidance"
./plak.sh panel domains dns update 301 rec-nope --content x 2>/dev/null && fail "missing record updated"
[ "$(dns_writes_count)" = "$dns_before" ] || fail "refused update wrote to the panel"

# delete: needs --yes, fresh expected works, stale expected conflicts
dns_before=$(dns_writes_count)
./plak.sh panel domains dns del 301 rec-txt 2>/dev/null && fail "delete without --yes"
[ "$(dns_writes_count)" = "$dns_before" ] || fail "unconfirmed delete wrote"
./plak.sh panel domains dns del 301 rec-mx --yes --expected-json '{"content":"wrong"}' 2>"$tmpdir/dns-del-conflict.txt" >/dev/null && fail "stale delete accepted"
grep -q "changed since you read it" "$tmpdir/dns-del-conflict.txt" || fail "delete conflict guidance"
./plak.sh panel domains dns del 301 rec-txt --yes --json > "$tmpdir/dns-del.json" || fail "dns del"
python3 - "$tmpdir/dns-del.json" <<'PY' || fail "dns del json"
import json, sys
r = json.load(open(sys.argv[1]))["data"]
assert r == {"id": "rec-txt", "deleted": True}, r
PY

# account isolation + dns scopes for writes
./plak.sh panel domains dns list 701 --account 7 --json > "$tmpdir/dns-shared.json" || fail "dns list shared account"
python3 - "$tmpdir/dns-shared.json" <<'PY' || fail "dns shared empty"
import json, sys
d = json.load(open(sys.argv[1]))
assert d["data"] == [], d
PY
./plak.sh panel domains dns add 301 --type TXT --name x --content y --account 8 2>"$tmpdir/dns-403w.txt" >/dev/null && fail "forbidden dns write accepted"
grep -q "domains:dns-write" "$tmpdir/dns-403w.txt" || fail "dns-write 403 hint"
./plak.sh panel domains dns list 301 --account 8 2>"$tmpdir/dns-403r.txt" >/dev/null && fail "forbidden dns read accepted"
grep -q "dns.view" "$tmpdir/dns-403r.txt" || fail "dns.view 403 hint"

# --- zone TLS settings (CLI-62): show, plan/permission preflight, update, uncertain ---
tls_writes_count() { dom_stats | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["tls_writes"]))'; }

./plak.sh panel domains tls alpha.example > "$tmpdir/tls-show.txt" || fail "tls show"
grep -q "minimum TLS 1.2" "$tmpdir/tls-show.txt" || fail "tls min version"
grep -q "TLS 1.3 off" "$tmpdir/tls-show.txt" || fail "tls 1.3 off"
grep -q "not available on this plan" "$tmpdir/tls-show.txt" || fail "tls 1.3 plan availability"
grep -q "Origin mode: flexible" "$tmpdir/tls-show.txt" || fail "tls origin mode"
grep -q "covered by the edge certificate" "$tmpdir/tls-show.txt" || fail "tls covered hostname"
grep -q "DNS-only" "$tmpdir/tls-show.txt" || fail "tls dns-only hostname"
grep -q "NOT covered" "$tmpdir/tls-show.txt" || fail "tls not-covered hostname"
./plak.sh panel domains tls 301 --json > "$tmpdir/tls-show.json" || fail "tls show json"
python3 - "$tmpdir/tls-show.json" <<'PY' || fail "tls show json shape"
import json, sys
d = json.load(open(sys.argv[1]))["data"]
assert d["visitor"]["min_tls_version"] == "1.2" and d["visitor"]["tls_1_3"] is False, d
assert d["visitor"]["supported_min_tls_versions"] == ["1.0", "1.1", "1.2"], d
assert d["visitor"]["can_edit"] is True and d["origin"]["can_edit"] is True, d
assert d["scope"]["other_hosts_possible"] is True, d
assert "BEGIN" not in open(sys.argv[1]).read()
PY

tls_before=$(tls_writes_count)
./plak.sh panel domains tls-update 301 --min-tls 1.3 --yes 2>"$tmpdir/tls-unavail.txt" >/dev/null && fail "plan-unavailable min TLS accepted"
grep -q "not available on this plan" "$tmpdir/tls-unavail.txt" || fail "tls unavailable guidance"
./plak.sh panel domains tls-update 301 --yes 2>/dev/null && fail "tls update without fields accepted"
./plak.sh panel domains tls-update 301 --mode strict 2>/dev/null && fail "tls update without --yes"
[ "$(tls_writes_count)" = "$tls_before" ] || fail "refused tls update wrote"

./plak.sh panel domains tls-update 301 --mode strict --yes --json > "$tmpdir/tls-upd.json" || fail "tls update mode"
python3 - "$tmpdir/tls-upd.json" <<'PY' || fail "tls update json"
import json, sys
d = json.load(open(sys.argv[1]))["data"]
assert d["origin"]["mode"] == "strict", d
PY
dom_stats > "$tmpdir/tls-stats.json" || fail "tls stats"
python3 - "$tmpdir/tls-stats.json" <<'PY' || fail "tls update patch body"
import json, sys
s = json.load(open(sys.argv[1]))
w = s["tls_writes"][-1]
assert w["path"] == "/api/v1/accounts/42/domains/301/tls", w
assert w["body"] == {"origin_mode": "strict"}, w
PY

./plak.sh panel domains tls-update 301 --min-tls 1.1 --tls13 off --yes >/dev/null || fail "tls update visitor"
dom_stats > "$tmpdir/tls-stats2.json" || fail "tls stats2"
python3 - "$tmpdir/tls-stats2.json" <<'PY' || fail "tls visitor patch body"
import json, sys
s = json.load(open(sys.argv[1]))
assert s["tls_writes"][-1]["body"] == {"min_tls_version": "1.1"}, s["tls_writes"][-1]  # tls_1_3 already off: only changes are sent
PY

tls_before=$(tls_writes_count)
./plak.sh panel domains tls-update 301 --mode strict --yes > "$tmpdir/tls-noop.txt" || fail "tls no-op update"
grep -q "already match" "$tmpdir/tls-noop.txt" || fail "tls no-op message"
[ "$(tls_writes_count)" = "$tls_before" ] || fail "tls no-op wrote"

./plak.sh panel domains tls 701 --account 7 --json > "$tmpdir/tls-member.json" || fail "tls member show"
python3 - "$tmpdir/tls-member.json" <<'PY' || fail "tls member read-only"
import json, sys
d = json.load(open(sys.argv[1]))["data"]
assert d["visitor"]["can_edit"] is False and d["origin"]["can_edit"] is False, d
PY
./plak.sh panel domains tls-update 701 --mode strict --yes --account 7 2>"$tmpdir/tls-member.err" >/dev/null && fail "member tls update accepted"
grep -q "not editable" "$tmpdir/tls-member.err" || fail "member tls guidance"
[ "$(tls_writes_count)" = "$tls_before" ] || fail "member tls update wrote"

dns_before_tls=$(tls_writes_count)
./plak.sh panel domains tls-update 302 --mode strict --yes 2>"$tmpdir/tls-uncertain.txt" >/dev/null && fail "uncertain tls write reported as success"
grep -qi "uncertain" "$tmpdir/tls-uncertain.txt" || fail "tls uncertain guidance"
[ $(( $(tls_writes_count) - dns_before_tls )) = "1" ] || fail "uncertain tls write repeated"
./plak.sh panel domains tls 302 --json > "$tmpdir/tls-302.json" || fail "tls 302 after uncertain"
python3 - "$tmpdir/tls-302.json" <<'PY' || fail "uncertain tls applied state visible"
import json, sys
d = json.load(open(sys.argv[1]))["data"]
assert d["origin"]["mode"] == "strict", d
PY

./plak.sh panel domains tls 301 --account 8 2>"$tmpdir/tls-403.txt" >/dev/null && fail "forbidden tls read accepted"
grep -q "tls.view" "$tmpdir/tls-403.txt" || fail "tls.view 403 hint"

# --- Registrar: search/check/quote/requests (CLI-63), agents never charge ---
req_posts_count() { dom_stats | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["req_posts"]))'; }

./plak.sh panel domains registrar search --q estudio 2>/dev/null && fail "registrar search without connection"
./plak.sh panel domains registrar search --connection 501 --q estudio --json > "$tmpdir/reg-search.json" || fail "registrar search"
python3 - "$tmpdir/reg-search.json" <<'PY' || fail "search json"
import json, sys
d = json.load(open(sys.argv[1]))["data"]
assert d[0]["name"] == "estudio.com" and d[0]["currency"] == "USD" and d[0]["registration_cents"] == 1298, d
PY
./plak.sh panel domains registrar search --connection 502 --q estudio --json > "$tmpdir/reg-search2.json" || fail "registrar search second connection"
python3 - "$tmpdir/reg-search2.json" <<'PY' || fail "search second connection pricing"
import json, sys
d = json.load(open(sys.argv[1]))["data"]
assert d[0]["currency"] == "EUR" and d[0]["registration_cents"] == 999, d
PY
./plak.sh panel domains registrar check --connection 501 --name taken.dev --name nuevo.com --json > "$tmpdir/reg-check.json" || fail "registrar check"
python3 - "$tmpdir/reg-check.json" <<'PY' || fail "check json"
import json, sys
d = json.load(open(sys.argv[1]))["data"]
assert d[0]["registrable"] is False and d[0]["reason"] == "domain_unavailable", d
assert d[1]["registrable"] is True, d
PY
./plak.sh panel domains registrar quote --connection 501 --domain nuevo.com --period 2 --json > "$tmpdir/reg-quote.json" || fail "registrar quote"
python3 - "$tmpdir/reg-quote.json" <<'PY' || fail "quote totals"
import json, sys
d = json.load(open(sys.argv[1]))["data"]
assert d["total_cents"] == 1298 + 1418 and d["currency"] == "USD" and d["period_years"] == 2, d
PY
./plak.sh panel domains registrar quote --connection 501 --domain taken.dev 2>"$tmpdir/reg-quote-taken.txt" >/dev/null && fail "quote for taken accepted"
grep -qi "not available" "$tmpdir/reg-quote-taken.txt" || fail "quote taken guidance"
./plak.sh panel domains registrar quote --connection 501 --domain premium.com 2>"$tmpdir/reg-quote-prem.txt" >/dev/null && fail "premium quote accepted"
grep -qi "premium" "$tmpdir/reg-quote-prem.txt" || fail "premium guidance"

req_before=$(req_posts_count)
./plak.sh panel domains request-create --connection 501 --domain NuevoExample.com --period 2 --json > "$tmpdir/req-create.json" || fail "request-create"
req_id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["request_id"])' "$tmpdir/req-create.json")
python3 - "$tmpdir/req-create.json" "$PANEL" "$req_id" <<'PY' || fail "request-create json"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["status"] == "pending_approval" and r["currency"] == "USD", r
assert r["quoted"]["total_cents"] == 1298 + 1418, r
assert r["account_id"] == 42 and r["resumed"] is False, r
assert r["detail_url"] == "%s/accounts/42/domain-requests/%s" % (sys.argv[2], sys.argv[3]), r
assert "external_account_id" not in r, r
assert "approve" not in json.dumps(r).lower().replace("pending_approval", ""), r
PY
[ $(( $(req_posts_count) - req_before )) = "1" ] || fail "create posts"
dom_stats > "$tmpdir/req-stats.json" || fail "req stats"
python3 - "$tmpdir/req-stats.json" <<'PY' || fail "create body carries idempotency key, no price"
import json, sys
posts = json.load(open(sys.argv[1]))["req_posts"]
rec = posts[-1]
assert rec["path"] == "/api/v1/accounts/42/domain-requests", rec
body = rec["body"]
assert body["connection_id"] == 501 and body["domain"] == "nuevoexample.com" and body["years"] == 2, body
assert body["idempotency_key"].startswith("plak-cli-"), body
assert "price" not in body and "currency" not in body and "total_cents" not in body, body
PY

# re-running the same creation resumes the stored request without a second POST
./plak.sh panel domains request-create --connection 501 --domain nuevoexample.com --period 2 --json > "$tmpdir/req-resumed.json" || fail "request-create resume"
python3 - "$tmpdir/req-resumed.json" "$req_id" <<'PY' || fail "resume json"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["request_id"] == sys.argv[2] and r["resumed"] is True, r
PY
[ "$(req_posts_count)" = $((req_before + 1)) ] || fail "resume posted again"

# same explicit key with different terms conflicts at the panel; new key hits already-active
./plak.sh panel domains request-create --connection 501 --domain conflicted.com --idempotency-key agent-key-1 --json > "$tmpdir/req-key1.json" || fail "explicit key create"
./plak.sh panel domains request-create --connection 501 --domain conflicted.com --period 3 --idempotency-key agent-key-1 2>"$tmpdir/req-conflict.txt" >/dev/null && fail "key conflict accepted"
grep -qi "idempotency" "$tmpdir/req-conflict.txt" || fail "key conflict guidance"
./plak.sh panel domains request-create --connection 501 --domain conflicted.com --period 2 --idempotency-key agent-key-2 2>"$tmpdir/req-active.txt" >/dev/null && fail "second active request accepted"
grep -qi "already exists" "$tmpdir/req-active.txt" || fail "already-active guidance"
# same domain on the other payer connection is a different request
./plak.sh panel domains request-create --connection 502 --domain conflicted.com --json > "$tmpdir/req-other-conn.json" || fail "create on second connection"
python3 - "$tmpdir/req-other-conn.json" <<'PY' || fail "second connection currency"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["currency"] == "EUR" and r["connection_id"] == 502, r
PY

# taken name never becomes a request
./plak.sh panel domains request-create --connection 501 --domain taken.dev 2>"$tmpdir/req-taken.txt" >/dev/null && fail "taken name requested"
grep -q "not registrable" "$tmpdir/req-taken.txt" || fail "taken create guidance"

# lost response after sending: same command resumes with the same key, exactly one request
req_before=$(req_posts_count)
./plak.sh panel domains request-create --connection 501 --domain timeout.example 2>"$tmpdir/req-timeout.txt" >/dev/null && fail "timeout create reported as success"
grep -qi "uncertain" "$tmpdir/req-timeout.txt" || fail "timeout uncertain guidance"
grep -qi "same" "$tmpdir/req-timeout.txt" || fail "timeout resume guidance"
./plak.sh panel domains request-create --connection 501 --domain timeout.example --json > "$tmpdir/req-timeout-resumed.json" || fail "timeout resume"
python3 - "$tmpdir/req-timeout-resumed.json" <<'PY' || fail "timeout resumed json"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["status"] == "pending_approval" and r["domain_name"] == "timeout.example", r
PY
./plak.sh panel domains requests --connection 501 --json > "$tmpdir/req-list-timeout.json" || fail "requests list after timeout"
python3 - "$tmpdir/req-list-timeout.json" <<'PY' || fail "exactly one timeout request"
import json, sys
d = json.load(open(sys.argv[1]))["data"]
assert len([r for r in d if r["domain_name"] == "timeout.example"]) == 1, d
PY

# polling a registering request to completion (GETs only)
./plak.sh panel domains request-create --connection 501 --domain slow.example --json > "$tmpdir/req-slow.json" || fail "slow create"
slow_id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["request_id"])' "$tmpdir/req-slow.json")
req_before=$(req_posts_count)
./plak.sh panel domains request "$slow_id" --wait 20 --poll 1 --json > "$tmpdir/req-slow-done.json" || fail "slow poll to registered"
python3 - "$tmpdir/req-slow-done.json" <<'PY' || fail "slow registered json"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["status"] == "registered" and r["price_changed"] is False, r
assert r["provider_registration_id"] == "reg-slow-1", r
PY
[ "$(req_posts_count)" = "$req_before" ] || fail "polling posted"

# terminal differentiation: failed vs manual_review
./plak.sh panel domains request-create --connection 501 --domain failed.example --json > "$tmpdir/req-failed.json" || fail "failed create"
python3 - "$tmpdir/req-failed.json" <<'PY' || fail "failed json"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["status"] == "failed" and r["last_error_code"] == "provider_error", r
PY
./plak.sh panel domains request-create --connection 501 --domain manual.example --json > "$tmpdir/req-manual.json" || fail "manual create"
manual_id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["request_id"])' "$tmpdir/req-manual.json")
set +e
./plak.sh panel domains request "$manual_id" --wait 3 --poll 1 --json > "$tmpdir/req-manual-wait.json" 2>/dev/null
manual_rc=$?
set -e
[ "$manual_rc" = "3" ] || fail "manual review rc"
python3 - "$tmpdir/req-manual-wait.json" <<'PY' || fail "manual review json"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["status"] == "manual_review" and r["manual_review"] is True, r
assert r["resume_command"].startswith("plak panel domains request"), r
PY

# list filters stay in the selected connection/account
./plak.sh panel domains requests --status pending_approval --json > "$tmpdir/req-list-status.json" || fail "requests list status"
python3 - "$tmpdir/req-list-status.json" <<'PY' || fail "list status filter"
import json, sys
d = json.load(open(sys.argv[1]))["data"]
assert d and all(r["status"] == "pending_approval" for r in d), d
PY
./plak.sh panel domains requests --connection 502 --json > "$tmpdir/req-list-502.json" || fail "requests list connection"
python3 - "$tmpdir/req-list-502.json" <<'PY' || fail "list connection filter"
import json, sys
d = json.load(open(sys.argv[1]))["data"]
assert d and all(r["connection_id"] == 502 for r in d), d
PY

# withdraw: confirmation, terminal state, second withdraw refused
./plak.sh panel domains request-create --connection 501 --domain withdrawme.com --json > "$tmpdir/req-wd.json" || fail "withdrawme create"
wd_id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["request_id"])' "$tmpdir/req-wd.json")
dom_stats > "$tmpdir/req-stats-wd.json" || fail "wd stats"
wd_before=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["req_deletes"])' "$tmpdir/req-stats-wd.json")
./plak.sh panel domains request-withdraw "$wd_id" 2>/dev/null && fail "withdraw without --yes"
./plak.sh panel domains request-withdraw "$wd_id" --yes --json > "$tmpdir/req-wd-out.json" || fail "request-withdraw"
python3 - "$tmpdir/req-wd-out.json" <<'PY' || fail "withdraw json"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["status"] == "withdrawn", r
PY
dom_stats > "$tmpdir/req-stats-wd2.json" || fail "wd stats2"
[ "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["req_deletes"])' "$tmpdir/req-stats-wd2.json")" = "$((wd_before + 1))" ] || fail "withdraw deletes"
./plak.sh panel domains request-withdraw "$wd_id" --yes 2>"$tmpdir/req-wd-twice.txt" >/dev/null && fail "second withdraw accepted"
grep -q "pending approval" "$tmpdir/req-wd-twice.txt" || fail "not withdrawable guidance"

# member receipt (account 7): no detail_url, no owner-only fields
./plak.sh panel domains request-create --connection 711 --domain member.example --account 7 --json > "$tmpdir/req-member.json" || fail "member create"
member_id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["request_id"])' "$tmpdir/req-member.json")
./plak.sh panel domains request "$member_id" --account 7 --json > "$tmpdir/req-member-show.json" || fail "member show"
python3 - "$tmpdir/req-member-show.json" <<'PY' || fail "member receipt has no detail_url"
import json, sys
raw = open(sys.argv[1]).read()
r = json.loads(raw)
assert r["detail_url"] is None, r
assert "external_account_id" not in r and "requested_by_user_id" not in r, r
assert "detail_url\":null" in raw.replace(" ", ""), raw
PY
./plak.sh panel domains requests --account 7 --json > "$tmpdir/req-list7.json" || fail "member list"
python3 - "$tmpdir/req-list7.json" "$req_id" <<'PY' || fail "member list isolation"
import json, sys
d = json.load(open(sys.argv[1]))["data"]
ids = [r["id"] for r in d]
assert sys.argv[2] not in ids and len(ids) == 1, d
PY

# revoked/wrong account: 403/404 without falling back to the creating account
./plak.sh panel domains request "$req_id" --account 8 2>"$tmpdir/req-403.txt" >/dev/null && fail "revoked account show accepted"
./plak.sh panel domains request 00000000-0000-4000-8000-999999999999 2>"$tmpdir/req-404.txt" >/dev/null && fail "unknown request accepted"
grep -q "account #42" "$tmpdir/req-404.txt" || fail "404 account hint"
./plak.sh panel domains request "$req_id" --account 7 2>/dev/null && fail "foreign account request visible"

# explicit --account stays in that account (member view: no connection name, no sites needed)
dom_stats > "$tmpdir/dom-before.json" || fail "stats before"
./plak.sh panel domains list --account 7 > "$tmpdir/dom-shared.txt" || fail "shared member list"
grep -q "shared.example" "$tmpdir/dom-shared.txt" || fail "member domains"
grep -q "#711" "$tmpdir/dom-shared.txt" || fail "member connection id fallback"
dom_stats > "$tmpdir/dom-after.json" || fail "stats after"
python3 - "$tmpdir/dom-before.json" "$tmpdir/dom-after.json" <<'PY' || fail "account isolation"
import json, sys
before = json.load(open(sys.argv[1])); after = json.load(open(sys.argv[2]))
assert after["gets_7"] == before["gets_7"] + 1, (before, after)
assert after["gets_42"] == before["gets_42"], (before, after)
PY

# 403 (no domains:manage) and 404 never fall back to another account
./plak.sh panel domains connections --account 8 2>"$tmpdir/dom-403.txt" >/dev/null && fail "forbidden connections accepted"
grep -q "domains:manage" "$tmpdir/dom-403.txt" || fail "403 domains hint"
dom_stats > "$tmpdir/dom-before404.json" || fail "stats before 404"
./plak.sh panel domains show 9999 --account 7 2>"$tmpdir/dom-404.txt" >/dev/null && fail "foreign domain accepted"
grep -q "account #7" "$tmpdir/dom-404.txt" || fail "404 account hint"
dom_stats > "$tmpdir/dom-after404.json" || fail "stats after 404"
python3 - "$tmpdir/dom-before404.json" "$tmpdir/dom-after404.json" <<'PY' || fail "404 fallback"
import json, sys
before = json.load(open(sys.argv[1])); after = json.load(open(sys.argv[2]))
assert after["gets_42"] == before["gets_42"], (before, after)
PY

# --- saved token never goes to another origin ---
./plak.sh panel sites --panel http://127.0.0.1:9 2>/dev/null && fail "cross-origin allowed"

# --- revoked token hints reconnect, keeps local file for explicit disconnect ---
python3 - "$PLAK_HOME/connection.json" <<PY
import json
p = "$PLAK_HOME/connection.json"
d = json.load(open(p))
d["token"] = "revoked"
json.dump(d, open(p, "w"))
PY
./plak.sh panel sites 2>"$tmpdir/revoked.txt" >/dev/null && fail "revoked accepted"
grep -q "reconnect" "$tmpdir/revoked.txt" || fail "revoked hint"
./plak.sh panel domains list 2>"$tmpdir/revoked-dom.txt" >/dev/null && fail "revoked domains accepted"
grep -q "reconnect" "$tmpdir/revoked-dom.txt" || fail "revoked domains hint"

echo "panel tests passed"

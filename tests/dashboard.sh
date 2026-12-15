#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT_DIR"

./compile.sh >/dev/null

tmpdir=$(mktemp -d)
server_pid=""
mailpit_pid=""
cleanup() {
    [ -n "$server_pid" ] && kill "$server_pid" 2>/dev/null || true
    [ -n "$mailpit_pid" ] && kill "$mailpit_pid" 2>/dev/null || true
    rm -rf "$tmpdir"
}
trap cleanup EXIT

fail() {
    echo "dashboard regression test failed: $1" >&2
    exit 1
}

# Poll a background job until it settles; prints the final job_status payload.
# Variables used here ($base, $host_header, $token) are set before it is called.
wait_job() {
    local id="$1" tries=0 out=""
    while [ "$tries" -lt 100 ]; do
        out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
            -H 'Content-Type: application/json' --data "{\"action\":\"job_status\",\"id\":\"$id\",\"csrf\":\"$token\"}" "$base/api.php" 2>/dev/null || true)
        if grep -q '"status":"done"' <<<"$out"; then printf '%s' "$out"; return 0; fi
        if grep -q '"status":"failed"' <<<"$out"; then printf '%s' "$out"; return 1; fi
        sleep 0.1
        tries=$((tries + 1))
    done
    printf '%s' "$out"
    return 1
}

if ! command -v php >/dev/null 2>&1; then
    echo "dashboard regression test skipped: php not available."
    exit 0
fi

# Hermetic: keep the prelude from adding real Homebrew/Linuxbrew tools.
export PLAK_NO_PATH_PRELUDE=1
source ./plak.sh >/dev/null

# Generate the real dashboard files into a temp HOME so create_gui_file runs
# against an isolated tree.
export HOME="$tmpdir/home"
mkdir -p "$HOME/Plak"
GUI_DIR="$HOME/Plak/App/gui"
ADMINER_DIR="$HOME/Plak/App/adminer"
CUSTOM_CADDY_DIR="$HOME/Plak/App/directives"
SITES_DIR="$HOME/Plak/Sites"
LOGS_DIR="$HOME/Plak/Logs"
CADDYFILE_PATH="$HOME/Plak/Caddyfile"
APP_DIR="$HOME/Plak/App"
mkdir -p "$SITES_DIR" "$GUI_DIR" "$CUSTOM_CADDY_DIR"

cp plak.sh "$tmpdir/plak.sh"
chmod +x "$tmpdir/plak.sh"
cat > "$tmpdir/gen.sh" <<GEN
set -euo pipefail
source "$tmpdir/plak.sh" >/dev/null
HOME="$HOME"
GUI_DIR="$GUI_DIR"
ADMINER_DIR="$ADMINER_DIR"
CUSTOM_CADDY_DIR="$CUSTOM_CADDY_DIR"
SITES_DIR="$SITES_DIR"
APP_DIR="$APP_DIR"
create_gui_file
GEN
bash "$tmpdir/gen.sh" >/dev/null

[ -f "$GUI_DIR/api.php" ] || fail "api.php was not generated"
[ -f "$GUI_DIR/index.php" ] || fail "index.php was not generated"
if grep -q 'PLACEHOLDER' "$GUI_DIR/api.php"; then
    fail "api.php placeholders were not substituted"
fi
grep -q "IS_WSL_PLACEHOLDER" "$GUI_DIR/api.php" && fail "IS_WSL placeholder was not substituted"

# Point the executable at a no-op stub so actions never touch the real stack.
cat > "$tmpdir/plak-stub" <<'STUB'
#!/usr/bin/env bash
case " $* " in
    *" login "*)
        echo "https://demo.localhost/wp-login.php?user_id=7&plak_site_login_token=abc1234"
        ;;
esac
exit 0
STUB
chmod +x "$tmpdir/plak-stub"
sed -i "s|^\\\$plak_site_path = .*|\\\$plak_site_path = '$tmpdir/plak-stub';|" "$GUI_DIR/api.php"

# A servable site so list_sites has data.
mkdir -p "$SITES_DIR/demo.localhost/public"
touch "$SITES_DIR/demo.localhost/public/wp-config.php"
# A static site for the editor picker and its HTML-file count.
mkdir -p "$SITES_DIR/static.localhost/public"
printf '<!doctype html><title>Static</title>\n' > "$SITES_DIR/static.localhost/public/index.html"
printf '<!doctype html><title>About</title>\n' > "$SITES_DIR/static.localhost/public/about.html"
mkdir -p "$HOME/Plak/Logs"
printf 'mailpit log line 1\nmailpit log line 2\n' > "$HOME/Plak/Logs/mailpit.log"

# Fixtures for the diagnostics panel (CLI-14): a shared PHP error log with
# entries from two sites, a per-site debug.log, and a Caddy access log.
mkdir -p "$SITES_DIR/demo.localhost/logs" "$SITES_DIR/demo.localhost/public/wp-content" "$HOME/Plak/Logs"
mkdir -p "$SITES_DIR/demo.localhost/private/snapshots/20260101-000000-aaa"
cat > "$HOME/Plak/Logs/errors.log" <<PHPERR
[29-Sep-2026 10:00:00 UTC] PHP Warning:  Undefined array key "x" in $SITES_DIR/demo.localhost/public/wp-content/themes/x/functions.php on line 12
[29-Sep-2026 10:00:00 UTC] PHP Warning:  Undefined array key "x" in $SITES_DIR/demo.localhost/public/wp-content/themes/x/functions.php on line 12
[29-Sep-2026 10:01:00 UTC] PHP Fatal error:  Uncaught Error: boom in $SITES_DIR/demo.localhost/public/wp-content/plugins/p/p.php on line 9
Stack trace:
#0 {main}
[29-Sep-2026 10:02:00 UTC] PHP Warning:  something unrelated in $SITES_DIR/other.localhost/public/x.php on line 1
PHPERR
cat > "$SITES_DIR/demo.localhost/public/wp-content/debug.log" <<'DEBUGLOG'
[29-Sep-2026 11:00:00 UTC] PHP Notice:  hello from debug
DEBUGLOG
now_ts=$(date +%s)
cat > "$SITES_DIR/demo.localhost/logs/caddy.log" <<ACCESS
{"level":"info","ts":$now_ts,"logger":"http.log.access","msg":"handled request","request":{"remote_ip":"127.0.0.1","method":"GET","host":"demo.localhost","uri":"/wp-admin/"},"size":100,"status":200,"duration":0.01}
{"level":"info","ts":$now_ts,"logger":"http.log.access","msg":"handled request","request":{"remote_ip":"127.0.0.1","method":"GET","host":"demo.localhost","uri":"/wp-admin/"},"size":100,"status":200,"duration":0.01}
{"level":"info","ts":$now_ts,"logger":"http.log.access","msg":"handled request","request":{"remote_ip":"127.0.0.1","method":"GET","host":"demo.localhost","uri":"/"},"size":200,"status":200,"duration":0.02}
{"level":"info","ts":$now_ts,"logger":"http.log.access","msg":"handled request","request":{"remote_ip":"127.0.0.1","method":"GET","host":"demo.localhost","uri":"/missing"},"size":0,"status":404,"duration":0.005}
{"level":"error","ts":$now_ts,"logger":"http.log.access","msg":"handled request","request":{"remote_ip":"127.0.0.1","method":"POST","host":"demo.localhost","uri":"/wp-admin/admin-ajax.php"},"size":0,"status":500,"duration":1.5}
{"level":"info","ts":$now_ts,"logger":"http.log.access","msg":"handled request","request":{"remote_ip":"127.0.0.1","method":"GET","host":"demo.localhost","uri":"/style.css"},"size":50,"status":200,"duration":0.003}
ACCESS

# The WP-CLI stub and its call log must exist (and be exported) before the PHP
# server starts, since the server process inherits its environment at launch.
cat > "$tmpdir/plak-wp-stub" <<'WPSTUB'
#!/usr/bin/env bash
echo "$*" >> "$WP_CALLS"
case "$*" in
    "add dashfail "*) echo 'Error: diagnostic provisioning failure'; exit 1 ;;
    *"core version"*) echo "6.7.1" ;;
    *"plugin list --field=status"*) printf 'active\ninactive\nmust-use\n' ;;
    *"theme list"*"--format=count"*) echo 2 ;;
    *"user list"*"--format=count"*) echo 4 ;;
    *"plugin list"*)
        echo '[{"name":"akismet","title":"Akismet","status":"active","version":"5.3","update":"none","file":"akismet/akismet.php"},{"name":"plak-helper","title":"Plak","status":"must-use","version":"1.0","update":"none","file":"plak-cli-helper.php"}]'
        ;;
    *"theme list"*)
        echo '[{"name":"twentytwentyfour","title":"Twenty Twenty-Four","status":"active","version":"1.2","update":"available","update_version":"1.3"},{"name":"twentytwentythree","title":"Twenty Twenty-Three","status":"inactive","version":"1.1","update":"none"}]'
        ;;
    *"user list"*)
        echo '[{"ID":"1","user_login":"admin","display_name":"Admin","user_email":"admin@example.test","roles":"administrator"},{"ID":"7","user_login":"editor","display_name":"Ed","user_email":"ed@example.test","roles":"editor"}]'
        ;;
    *"cron event list"*)
        echo '[{"hook":"wp_version_check","next_run_gmt":"2026-09-29 18:00:00","recurrence":"twicedaily","interval":43200},{"hook":"my_single_task","next_run_gmt":"2026-09-29 19:00:00","recurrence":false,"interval":false}]'
        ;;
    *"cron event run"*)
        echo "Success: Ran 1 of 1 events."
        ;;
    *"login demo"*)
        echo "https://demo.localhost/wp-login.php?user_id=7&plak_site_login_token=abc1234"
        ;;
    *"snapshot"*"list"*)
        echo '[{"id":"20260101-000000-aaa","created":"2026-01-01T00:00:00Z","type":"wordpress","note":"first","files_bytes":1024,"db_bytes":2048}]'
        ;;
    *"snapshot"*"create"*)
        echo '{"id":"20260101-000001-bbb","site":"demo","type":"wordpress","note":"x"}'
        ;;
    *"snapshot"*"restore"*)
        echo 'Restored demo.localhost from snapshot 20260101-000000-aaa.'
        ;;
    *"snapshot"*"delete"*)
        echo 'Deleted snapshot 20260101-000000-aaa.'
        ;;
    *"snapshot"*"export"*)
        prev=""; out=""
        for a in "$@"; do
            [ "$prev" = "--output" ] && out="$a"
            prev="$a"
        done
        if [ -n "$out" ]; then printf 'PK-STUB-EXPORT' > "$out"; fi
        echo "Exported snapshot."
        ;;
    import\ *|*" import "*)
        echo "Imported."
        ;;
    *"plugin deactivate"*) echo "Success: Deactivated." ;;
esac
exit 0
WPSTUB
chmod +x "$tmpdir/plak-wp-stub"
sed -i "s|^\\\$plak_site_path = .*|\\\$plak_site_path = '$tmpdir/plak-wp-stub';|" "$GUI_DIR/api.php"
export WP_CALLS="$tmpdir/wp-calls.log"
: > "$WP_CALLS"

# A Mailpit API double for the mail panel (CLI-15). Serves canned messages,
# a HTML body (with a script and a cid: image), and records seen/delete calls.
cat > "$tmpdir/mailpit.php" <<'MAILPIT'
<?php
$path = parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH);
$method = $_SERVER['REQUEST_METHOD'];
if ($method === 'GET' && $path === '/api/v1/messages') {
    header('Content-Type: application/json');
    echo json_encode([
        'total' => 2, 'unread' => 1, 'count' => 2, 'start' => 0,
        'messages' => [
            ['ID' => 'm1', 'From' => ['Name' => 'WordPress', 'Address' => 'wordpress@demo.localhost'], 'To' => [['Name' => '', 'Address' => 'admin@example.test']], 'Subject' => 'Reset password', 'Created' => '2026-09-29T10:00:00Z', 'Read' => false, 'Size' => 1234, 'Attachments' => 0, 'Snippet' => 'Click to reset'],
            ['ID' => 'm2', 'From' => ['Name' => 'Other', 'Address' => 'noreply@other.test'], 'To' => [['Name' => '', 'Address' => 'x@y.test']], 'Subject' => 'Unattributed', 'Created' => '2026-09-29T11:00:00Z', 'Read' => true, 'Size' => 500, 'Attachments' => 1, 'Snippet' => 'hello'],
        ],
    ]);
    exit;
}
if ($method === 'GET' && preg_match('#^/api/v1/message/([^/]+)$#', $path, $m)) {
    header('Content-Type: application/json');
    echo json_encode([
        'ID' => $m[1],
        'From' => ['Name' => 'WordPress', 'Address' => 'wordpress@demo.localhost'],
        'To' => [['Name' => '', 'Address' => 'admin@example.test']],
        'Subject' => 'Reset password',
        'Date' => '2026-09-29T10:00:00Z',
        'HTML' => '<p>Hi there</p><script>alert(1)</script><a href="https://demo.localhost/wp-login.php?key=abc">Reset</a><img src="cid:img1">',
        'Text' => 'Reset: https://demo.localhost/wp-login.php?key=abc',
        'Headers' => ['Subject' => 'Reset password'],
        'Attachments' => [],
        'Inline' => [['PartID' => '2', 'ContentType' => 'image/png', 'ContentID' => 'img1']],
    ]);
    exit;
}
if ($method === 'GET' && preg_match('#^/api/v1/message/([^/]+)/part/(\d+)$#', $path, $m)) {
    header('Content-Type: image/png');
    echo base64_decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');
    exit;
}
if ($method === 'PUT' && $path === '/api/v1/messages') {
    file_put_contents(getenv('MAILPIT_LOG'), 'PUT ' . file_get_contents('php://input') . "\n", FILE_APPEND);
    header('Content-Type: application/json'); echo '{}'; exit;
}
if ($method === 'DELETE' && $path === '/api/v1/messages') {
    file_put_contents(getenv('MAILPIT_LOG'), 'DELETE ' . file_get_contents('php://input') . "\n", FILE_APPEND);
    header('Content-Type: application/json'); echo '{}'; exit;
}
http_response_code(404);
echo '{}';
MAILPIT
export MAILPIT_LOG="$tmpdir/mailpit.log"
: > "$MAILPIT_LOG"
mailpit_port=$(( (RANDOM % 2000) + 22000 ))
php -S 127.0.0.1:"$mailpit_port" "$tmpdir/mailpit.php" >/dev/null 2>&1 &
mailpit_pid=$!
export PLAK_MAILPIT_URL="http://127.0.0.1:$mailpit_port"

# Serve the generated dashboard with PHP's built-in server so $_GET, $_SERVER
# and php://input behave as they do under FrankenPHP.
port=$(( (RANDOM % 2000) + 20000 ))
php -d opcache.enable=0 -d opcache.enable_cli=0 -S 127.0.0.1:"$port" -t "$GUI_DIR" >/dev/null 2>&1 &
server_pid=$!
base="http://127.0.0.1:$port"

for _ in $(seq 1 50); do
    curl -fsS "$base/index.php" > "$tmpdir/first-index" 2>/dev/null && break
    sleep 0.1
done

# A first page visit must already have a usable token before any API call.
[ -f "$HOME/Plak/cache/dashboard-token" ] || fail 'first dashboard page did not initialize CSRF'
first_token=$(cat "$HOME/Plak/cache/dashboard-token")
grep -q "const CSRF_TOKEN = '$first_token'" "$tmpdir/first-index" || fail 'first dashboard page embedded an empty or different token'
grep -q 'class="local-context"' "$tmpdir/first-index" || fail 'dashboard lacks the local context bar'
grep -q 'class="sidebar"' "$tmpdir/first-index" || fail 'dashboard lacks the panel sidebar'
grep -q 'Local overview' "$tmpdir/first-index" || fail 'dashboard lacks the local overview heading'
grep -q '/plak-fonts.css?v=' "$tmpdir/first-index" || fail 'dashboard does not load the local fonts'
grep -q '@font-face .*"DM Sans".*data:font/woff2;base64,d09GMg' "$GUI_DIR/plak-fonts.css" || fail 'dashboard lacks DM Sans'
grep -q '@font-face .*"IBM Plex Mono".*data:font/woff2;base64,d09GMg' "$GUI_DIR/plak-fonts.css" || fail 'dashboard lacks IBM Plex Mono'
grep -q 'plak-theme' "$tmpdir/first-index" || fail 'dashboard does not use the shared theme key'
grep -q 'site-table-head' "$tmpdir/first-index" || fail 'dashboard lacks the sites table header'
grep -q 'editor-view' "$tmpdir/first-index" || fail 'dashboard lacks the editor picker view'
grep -q 'services-view' "$tmpdir/first-index" || fail 'dashboard lacks the services view'
grep -q 'paletteOpen' "$tmpdir/first-index" || fail 'dashboard lacks the command palette'
grep -q 'Keyboard shortcuts' "$tmpdir/first-index" || fail 'dashboard lacks the shortcuts sheet'
grep -q 'action=static_sites' "$tmpdir/first-index" || fail 'dashboard does not load static sites'
grep -q 'action=services' "$tmpdir/first-index" || fail 'dashboard does not load services'
grep -q 'data-lang-toggle' "$tmpdir/first-index" || fail 'dashboard lacks the language switcher'
grep -q 'data-lang-option="es"' "$tmpdir/first-index" || fail 'dashboard lacks the Spanish language option'
grep -q '/i18n.js' "$tmpdir/first-index" || fail 'dashboard does not load i18n.js'
grep -q 'data-i18n-pending' "$GUI_DIR/index.php" || fail 'dashboard lacks the i18n first-paint guard'
grep -q '"es"' "$GUI_DIR/i18n.js" || fail 'dashboard i18n assets lack Spanish'
grep -q '"pt"' "$GUI_DIR/i18n.js" || fail 'dashboard i18n assets lack Portuguese'
grep -q '"fr"' "$GUI_DIR/i18n.js" || fail 'dashboard i18n assets lack French'
grep -q 'window.PlakI18n' "$GUI_DIR/i18n.js" || fail 'dashboard i18n runtime is missing'
grep -q '<body x-data="dashboard">' "$tmpdir/first-index" || fail 'dashboard must not call init twice via x-init'
grep -q "o: 'overview', w: 'websites', e: 'editor', s: 'services'" "$tmpdir/first-index" || fail 'dashboard shortcut mapping deviates from the panel convention'
grep -q 'Cache-Control: no-store' "$GUI_DIR/index.php" || fail 'dashboard HTML can be cached after an upgrade'
grep -q 'https://cloud.plak.io/' "$GUI_DIR/index.php" || fail 'Open cloud panel does not point to production'
grep -q 'Cache-Control: no-store' "$GUI_DIR/api.php" || fail 'dashboard API can be cached after an upgrade'
HOME="$tmpdir/service-home" php "$GUI_DIR/index.php" > "$tmpdir/service-index"
grep -q "const CSRF_TOKEN = '$first_token'" "$tmpdir/service-index" || fail 'service HOME changed the dashboard user/token'

# --- GET list_sites works (read-only) ---
list_out=$(curl -fsS "$base/api.php?action=list_sites")
grep -q '"name":"demo"' <<<"$list_out" || fail "list_sites did not return the demo site"

# --- GET static_sites feeds the editor picker ---
static_out=$(curl -fsS "$base/api.php?action=static_sites")
grep -q '"name":"static"' <<<"$static_out" || fail "static_sites did not return the static site: $static_out"
grep -q '"html_files":2' <<<"$static_out" || fail "static_sites did not count HTML files: $static_out"
if grep -q '"name":"demo"' <<<"$static_out"; then fail "static_sites included a WordPress site"; fi

# --- GET services feeds the Services page and topbar dots ---
services_out=$(curl -fsS "$base/api.php?action=services")
grep -q '"caddy"' <<<"$services_out" || fail "services did not return Caddy: $services_out"
grep -q '"mariadb"' <<<"$services_out" || fail "services did not return MariaDB: $services_out"
grep -q '"mailpit"' <<<"$services_out" || fail "services did not return Mailpit: $services_out"
grep -q '"all_running"' <<<"$services_out" || fail "services did not return all_running: $services_out"

# --- GET service_logs reads the local log tail ---
logs_out=$(curl -fsS "$base/api.php?action=service_logs&service=mailpit")
grep -q '"success":true' <<<"$logs_out" || fail "service_logs failed: $logs_out"
grep -q 'mailpit log line 2' <<<"$logs_out" || fail "service_logs omitted the log tail: $logs_out"

# api.php creates the shared CSRF token on first use.
[ -f "$HOME/Plak/cache/dashboard-token" ] || fail "dashboard token was not created"
token=$(cat "$HOME/Plak/cache/dashboard-token")
[ "$token" = "$first_token" ] || fail 'API rotated the token after the initial page load'
[ "${#token}" -ge 32 ] || fail "dashboard token is too short"

host_header="Host: plak.localhost"

# --- POST without Origin/Referer is rejected ---
post_out=$(curl -sS -X POST -H "$host_header" -H 'Content-Type: application/json' \
    --data '{"action":"reload_server"}' "$base/api.php" 2>/dev/null || true)
grep -q 'Cross-origin request blocked' <<<"$post_out" || fail "api.php did not block a POST without Origin"

# --- POST with a bad Origin is rejected ---
post_out=$(curl -sS -X POST -H "$host_header" -H 'Origin: https://evil.example' \
    -H 'Content-Type: application/json' --data '{"action":"reload_server"}' "$base/api.php" 2>/dev/null || true)
grep -q 'Cross-origin request blocked' <<<"$post_out" || fail "api.php did not block a cross-origin POST"

# --- POST with a matching Origin but no CSRF token is rejected ---
post_out=$(curl -sS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data '{"action":"reload_server"}' "$base/api.php" 2>/dev/null || true)
grep -q 'CSRF' <<<"$post_out" || fail "api.php did not require a CSRF token"

# --- POST with matching Origin and a wrong CSRF token is rejected ---
post_out=$(curl -sS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data '{"action":"reload_server","csrf":"nope"}' "$base/api.php" 2>/dev/null || true)
grep -q 'CSRF' <<<"$post_out" || fail "api.php accepted a wrong CSRF token"

# --- POST with matching Origin and a valid token reaches the action ---
post_out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"reload_server\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"success":true' <<<"$post_out" || fail "api.php rejected a valid same-origin POST with the right token: $post_out"

# --- site_info runs on demand and reports WordPress details ---
info_out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_info\",\"site_name\":\"demo\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"wp_version":"6.7.1"' <<<"$info_out" || fail "site_info did not report the WP version: $info_out"
grep -q '"plugins":3,"active_plugins":1,"themes":2,"users":4' <<<"$info_out" || fail 'wrong WordPress summary counters'

# --- Plugin listing omits the remote update check by default ---
: > "$WP_CALLS"
plugins_out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_plugins\",\"site_name\":\"demo\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"must-use"' <<<"$plugins_out" || fail "plugin list did not expose the must-use state: $plugins_out"
grep -q -- '--skip-update-check' "$WP_CALLS" || fail "default plugin list did not skip the remote update check"

# --- Explicit update check drops the skip flag ---
check_out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_plugins\",\"site_name\":\"demo\",\"check\":true,\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"checked":true' <<<"$check_out" || fail "explicit check was not acknowledged"

# --- Theme listing shows update availability ---
themes_out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_themes\",\"site_name\":\"demo\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"update":"available"' <<<"$themes_out" || fail "theme list did not report an available update: $themes_out"

# --- Plugin op runs with validated slug and allowed op ---
: > "$WP_CALLS"
op_out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_plugin_op\",\"site_name\":\"demo\",\"slug\":\"akismet\",\"op\":\"deactivate\",\"status\":\"active\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"success":true' <<<"$op_out" || fail "valid plugin op failed: $op_out"
grep -q 'plugin deactivate akismet' "$WP_CALLS" || fail "plugin op did not invoke the expected command"

# --- An arbitrary op is rejected ---
bad_out=$(curl -sS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_plugin_op\",\"site_name\":\"demo\",\"slug\":\"akismet\",\"op\":\"eval\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q 'Invalid operation' <<<"$bad_out" || fail "api.php accepted an arbitrary op"

# --- A shell-ish slug is rejected ---
bad_out=$(curl -sS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_plugin_op\",\"site_name\":\"demo\",\"slug\":\"a;rm -rf\",\"op\":\"delete\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q 'Invalid operation' <<<"$bad_out" || fail "api.php accepted an unsafe slug"

# --- Deactivating a must-use plugin is refused ---
mu_out=$(curl -sS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_plugin_op\",\"site_name\":\"demo\",\"slug\":\"plak-helper\",\"op\":\"deactivate\",\"status\":\"must-use\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q 'Must-use' <<<"$mu_out" || fail "api.php allowed deactivating a must-use plugin"

# --- CLI-13: users list keeps identity and roles ----------------------------
users_out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_users\",\"site_name\":\"demo\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"user_login":"editor"' <<<"$users_out" || fail "site_users did not list the editor: $users_out"
grep -q '"roles":"editor"' <<<"$users_out" || fail "site_users dropped non-administrator roles: $users_out"

# --- CLI-13: one-time login link can target a non-administrator -------------
: > "$WP_CALLS"
login_out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_user_login\",\"site_name\":\"demo\",\"user_login\":\"editor\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"success":true' <<<"$login_out" || fail "site_user_login failed for a non-admin: $login_out"
grep -q '/wp-login.php' <<<"$login_out" || fail "site_user_login did not return a login URL: $login_out"

# --- CLI-13: cron listing and controlled runs -------------------------------
cron_out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_cron\",\"site_name\":\"demo\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"hook":"wp_version_check"' <<<"$cron_out" || fail "site_cron did not list events: $cron_out"

: > "$WP_CALLS"
cron_run=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_cron_run\",\"site_name\":\"demo\",\"hook\":\"wp_version_check\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"success":true' <<<"$cron_run" || fail "site_cron_run failed: $cron_run"
grep -q 'cron event run wp_version_check' "$WP_CALLS" || fail "site_cron_run did not run the requested hook"

curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_cron_run\",\"site_name\":\"demo\",\"hook\":\"--due-now\",\"csrf\":\"$token\"}" "$base/api.php" >/dev/null
grep -q 'cron event run --due-now' "$WP_CALLS" || fail "site_cron_run did not support --due-now"

bad_cron=$(curl -sS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_cron_run\",\"site_name\":\"demo\",\"hook\":\"x; rm -rf /\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q 'Invalid cron hook' <<<"$bad_cron" || fail "api.php accepted an unsafe cron hook"

# --- CLI-13: WP-CLI console passes arguments as data ------------------------
: > "$WP_CALLS"
console_out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_wpcli\",\"site_name\":\"demo\",\"args\":[\"option\",\"get\",\"siteurl; rm -rf /\"],\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"exit_code":0' <<<"$console_out" || fail "site_wpcli did not report the exit code: $console_out"
grep -Fq "option get siteurl; rm -rf /" "$WP_CALLS" || fail "site_wpcli did not pass arguments as a single argv element"

empty_console=$(curl -sS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_wpcli\",\"site_name\":\"demo\",\"args\":[],\"csrf\":\"$token\"}" "$base/api.php")
grep -q 'No command provided' <<<"$empty_console" || fail "site_wpcli accepted an empty command"

# --- CLI-14: logs by source, site filtering and repeat grouping -------------
logs_php=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_logs\",\"site_name\":\"demo\",\"source\":\"php\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q 'Undefined array key' <<<"$logs_php" || fail "site_logs did not read the PHP error log: $logs_php"
grep -q '"count":2' <<<"$logs_php" || fail "site_logs did not group consecutive repeats"
if grep -q 'something unrelated' <<<"$logs_php"; then fail "site_logs leaked another site's PHP errors"; fi
grep -q '"available":{"php":true,"debug":true,"access":true}' <<<"$logs_php" || fail "site_logs did not report source availability"

logs_debug=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_logs\",\"site_name\":\"demo\",\"source\":\"debug\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q 'hello from debug' <<<"$logs_debug" || fail "site_logs did not read debug.log"

logs_fatal=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_logs\",\"site_name\":\"demo\",\"source\":\"php\",\"level\":\"fatal error\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"level":"fatal error"' <<<"$logs_fatal" || fail "level filter dropped the fatal error: $logs_fatal"
if grep -q 'Undefined array key' <<<"$logs_fatal"; then fail "fatal-only filter let warnings through"; fi

logs_q=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_logs\",\"site_name\":\"demo\",\"source\":\"php\",\"q\":\"Uncaught\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q 'Uncaught Error' <<<"$logs_q" || fail "log search did not match: $logs_q"

logs_access=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_logs\",\"site_name\":\"demo\",\"source\":\"access\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q 'admin-ajax.php' <<<"$logs_access" || fail "site_logs did not parse the access log: $logs_access"
grep -q '"count":2' <<<"$logs_access" || fail "access log repeats were not grouped"

logs_bad=$(curl -sS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_logs\",\"site_name\":\"demo\",\"source\":\"../../etc\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q 'Unknown log source' <<<"$logs_bad" || fail "site_logs accepted an unknown source"

# --- CLI-14: traffic aggregation and explicit classification ----------------
traffic=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_traffic\",\"site_name\":\"demo\",\"period\":\"24h\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"requests":6' <<<"$traffic" || fail "traffic did not count every request: $traffic"
grep -q '"errors":2' <<<"$traffic" || fail "traffic did not count 4xx/5xx responses: $traffic"
grep -q '"server_errors":1' <<<"$traffic" || fail "traffic did not count 5xx responses"
grep -q '"admin":2' <<<"$traffic" || fail "traffic misclassified admin requests: $traffic"
grep -q '"pages":2' <<<"$traffic" || fail "traffic misclassified pages: $traffic"
grep -q '"ajax_rest":1' <<<"$traffic" || fail "traffic misclassified AJAX/REST: $traffic"
grep -q '"assets":1' <<<"$traffic" || fail "traffic misclassified assets: $traffic"
grep -q '"duration_ms":1500' <<<"$traffic" || fail "traffic slow list lost the slowest request"
grep -q 'analytics' <<<"$traffic" || fail "traffic did not disclaim production analytics"

traffic_1h=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"site_traffic\",\"site_name\":\"demo\",\"period\":\"1h\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"requests":6' <<<"$traffic_1h" || fail "traffic 1h window dropped recent requests"

# --- CLI-15: mail list, attribution and the global fallback -----------------
mail_all=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"mail_messages\",\"scope\":\"all\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q 'Reset password' <<<"$mail_all" || fail "mail_messages did not list mail: $mail_all"
grep -q 'Unattributed' <<<"$mail_all" || fail "global mail view dropped unattributable mail"
grep -q '"site":"demo.localhost"' <<<"$mail_all" || fail "mail attribution did not match the site domain"
grep -q 'configured maximum' <<<"$mail_all" || fail "mail retention policy was not stated"

mail_site=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"mail_messages\",\"scope\":\"site\",\"site_name\":\"demo\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q 'Reset password' <<<"$mail_site" || fail "per-site mail view dropped the site's mail: $mail_site"
if grep -q 'Unattributed' <<<"$mail_site"; then fail "per-site mail view leaked unattributed mail"; fi

# --- CLI-15: detail sanitizes HTML, extracts links, resolves cid: images ----
: > "$MAILPIT_LOG"
detail=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"mail_message\",\"id\":\"m1\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"success":true' <<<"$detail" || fail "mail_message failed: $detail"
if grep -q 'alert(1)' <<<"$detail"; then fail "mail HTML was not sanitized"; fi
grep -q 'base64,' <<<"$detail" || fail "inline cid image was not resolved to a data URI: $detail"
grep -q 'wp-login.php?key=abc' <<<"$detail" || fail "message links were not extracted"
grep -q 'PUT' "$MAILPIT_LOG" || fail "opening a message did not mark it read"

# --- CLI-15: seen and delete go through Mailpit -----------------------------
: > "$MAILPIT_LOG"
curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"mail_seen\",\"ids\":[\"m2\"],\"read\":false,\"csrf\":\"$token\"}" "$base/api.php" >/dev/null
grep -q '"IDs":\["m2"\]' "$MAILPIT_LOG" || fail "mail_seen did not reach Mailpit"
grep -q '"Read":false' "$MAILPIT_LOG" || fail "mail_seen ignored the read flag"

curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"mail_delete\",\"ids\":[\"m1\"],\"csrf\":\"$token\"}" "$base/api.php" >/dev/null
grep -q 'DELETE' "$MAILPIT_LOG" || fail "mail_delete did not reach Mailpit"

# --- CLI-15: a stopped Mailpit is reported as offline, not as empty --------
kill "$mailpit_pid" 2>/dev/null || true
mailpit_pid=""
offline_out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"mail_messages\",\"scope\":\"all\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"offline":true' <<<"$offline_out" || fail "a stopped Mailpit was not reported as offline: $offline_out"

# --- CLI-16: snapshot listing and background create -------------------------
snaps=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"snapshots\",\"site_name\":\"demo\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"note":"first"' <<<"$snaps" || fail "snapshots did not list existing snapshots: $snaps"

: > "$WP_CALLS"
create=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"snapshot_create\",\"site_name\":\"demo\",\"note\":\"before upgrade\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"success":true' <<<"$create" || fail "snapshot_create was rejected: $create"
jid=$(sed -E 's/.*"job":"([a-f0-9]+)".*/\1/' <<<"$create")
[ "${#jid}" -eq 16 ] || fail "snapshot_create did not return a job id: $create"
jobdone=$(wait_job "$jid") || fail "snapshot create job failed: $jobdone"
grep -q '"status":"done"' <<<"$jobdone" || fail "snapshot create job did not finish: $jobdone"
grep -q 'snapshot demo create' "$WP_CALLS" || fail "snapshot create did not run the CLI"

# --- CLI-16: restore and import also run as jobs ----------------------------
restore=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"snapshot_restore\",\"site_name\":\"demo\",\"id\":\"20260101-000000-aaa\",\"csrf\":\"$token\"}" "$base/api.php")
rjid=$(sed -E 's/.*"job":"([a-f0-9]+)".*/\1/' <<<"$restore")
[ "${#rjid}" -eq 16 ] || fail "snapshot_restore did not return a job id: $restore"
wait_job "$rjid" >/dev/null || fail "restore job failed"
grep -q 'snapshot demo restore 20260101-000000-aaa --yes' "$WP_CALLS" || fail "restore did not run the CLI with --yes"

# --- CLI-16: delete is synchronous ------------------------------------------
del=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"snapshot_delete\",\"site_name\":\"demo\",\"id\":\"20260101-000000-aaa\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"success":true' <<<"$del" || fail "snapshot_delete failed: $del"

# --- CLI-16: download needs the token and streams the export ----------------
code=$(curl -s -o /dev/null -w '%{http_code}' "$base/api.php?action=download_snapshot&site=demo&id=20260101-000000-aaa")
[ "$code" = "403" ] || fail "download without a token returned $code, expected 403"
curl -fsS "$base/api.php?action=download_snapshot&site=demo&id=20260101-000000-aaa&token=$token" -o "$tmpdir/dl.zip"
[ "$(cat "$tmpdir/dl.zip")" = "PK-STUB-EXPORT" ] || fail "download did not stream the exported backup"

# --- CLI-16: import upload runs as a job; bad archives are refused ----------
printf 'PK-STUB' > "$tmpdir/backup.zip"
: > "$WP_CALLS"
imp=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -F "action=import_site" -F "csrf=$token" -F "site_name=imported" -F "backup=@$tmpdir/backup.zip" "$base/api.php")
grep -q '"success":true' <<<"$imp" || fail "import upload was rejected: $imp"
ijid=$(sed -E 's/.*"job":"([a-f0-9]+)".*/\1/' <<<"$imp")
[ "${#ijid}" -eq 16 ] || fail "import did not return a job id: $imp"
wait_job "$ijid" >/dev/null || fail "import job failed"
grep -q 'import imported' "$WP_CALLS" || fail "import did not run plak import"

printf 'x' > "$tmpdir/notes.txt"
bad_import=$(curl -sS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -F "action=import_site" -F "csrf=$token" -F "site_name=badimport" -F "backup=@$tmpdir/notes.txt" "$base/api.php")
grep -q 'Unsupported archive' <<<"$bad_import" || fail "import accepted a non-archive upload: $bad_import"

# --- Manual creation is independent of optional agent tools -----------------
: > "$WP_CALLS"
add_out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"add_site\",\"site_name\":\"dashagent\",\"agent\":true,\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"success":true' <<<"$add_out" || fail "add_site (agent on) failed: $add_out"
grep -q 'add dashagent' "$WP_CALLS" || fail "add_site did not run plak add"
grep -q -- '--agent ' "$WP_CALLS" || fail 'checked agent box did not explicitly opt in'
if grep -q -- '--no-agent' "$WP_CALLS"; then
    fail "checked agent box still passed --no-agent"
fi

add_out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"add_site\",\"site_name\":\"dashplain\",\"agent\":false,\"csrf\":\"$token\"}" "$base/api.php")
grep -q -- '--no-agent' "$WP_CALLS" || fail "unchecked agent box did not pass --no-agent"
: > "$WP_CALLS"
add_out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"add_site\",\"site_name\":\"dashmanual\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"success":true' <<< "$add_out" || fail 'manual creation failed'
grep -q -- '--no-agent' "$WP_CALLS" || fail 'omitted agent option inherited the CLI agent default'
grep -q "agent: false" "$GUI_DIR/index.php" || fail 'agent preparation is enabled by default in manual form'
grep -q 'static (no WordPress)' "$GUI_DIR/index.php" || fail 'static site option is missing from the add form'
grep -q 'x-model.boolean="newSite.isStatic"' "$GUI_DIR/index.php" || fail 'site type must be passed as a boolean'
grep -q 'is_static: isStatic' "$GUI_DIR/index.php" || fail 'dashboard add does not send is_static'
grep -q 'x-text="newSite.output"' "$GUI_DIR/index.php" || fail 'creation error details are hidden from users'
add_out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"add_site\",\"site_name\":\"dashfail\",\"agent\":false,\"csrf\":\"$token\"}" "$base/api.php")
grep -q '"success":false' <<< "$add_out" || fail 'provisioning failure was reported as success'
grep -q 'diagnostic provisioning failure' <<< "$add_out" || fail 'API discarded the provisioning error details'
if command -v node >/dev/null 2>&1; then
    curl -fsS -H "$host_header" "$base/index.php" > "$tmpdir/rendered-index"
    node - "$tmpdir/rendered-index" <<'JS'
const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const html = fs.readFileSync(process.argv[2], 'utf8');
let factory;
const context = {
    document: { addEventListener: (name, callback) => { if (name === 'alpine:init') callback(); } },
    Alpine: { data: (name, callback) => { if (name === 'dashboard') factory = callback; } },
    localStorage: { getItem: () => null }, window: {},
};
vm.createContext(context);
for (const match of html.matchAll(/<script>([\s\S]*?)<\/script>/g)) vm.runInContext(match[1], context);
const dashboard = factory();
const ui = factory();
ui.sites = Array.from({length: 7}, (_, i) => ({
    name: `example-${i}`, domain: `https://example-${i}.localhost`, modified_at: i + 1,
    type: i === 0 ? 'Static' : 'WordPress', multisite_mode: i === 1 ? 'subdomains' : null,
}));
const names = () => Array.from(ui.filteredSites, site => site.name);
assert.deepEqual(names(), ['example-6', 'example-5', 'example-4', 'example-3', 'example-2']);
ui.filter = 'example-0';
assert.deepEqual(names(), ['example-0']);
ui.typeFilter = 'WordPress';
assert.deepEqual(names(), []);
ui.filter = '';
ui.typeFilter = 'Multisite';
assert.deepEqual(names(), ['example-1']);
ui.clearAllFilters();
ui.view = 'websites';
assert.equal(names().length, 7);
assert.equal(names()[0], 'example-0');
ui.detailSite = ui.sites[0];
assert.equal(ui.detailSections.some(s => s.key === 'plugins'), false);
ui.detailSite = ui.sites[1];
assert.equal(ui.detailSections.some(s => s.key === 'network'), true);
ui.singleKeys = false;
let opened = false;
ui.openPalette = () => { opened = true; };
const press = (key, ctrlKey = false) => ui.handleShortcuts({
    key, ctrlKey, target: {tagName: 'A', closest: () => null}, preventDefault() {},
});
for (const key of ['g', 's', 'a', 't', '?', '/']) press(key);
assert.equal(ui.adding || ui.shortcutsOpen || opened, false);
assert.equal(ui.theme, 'light');
assert.equal(ui.pendingGo, 0);
press('k', true);
assert.equal(opened, true);
assert.equal(dashboard.newSite.agent, false);
dashboard.newSite.name = 'manual';
dashboard.adding = true;
dashboard.showSnack = () => {};
const calls = [];
dashboard.apiPost = async (action, payload) => {
    calls.push({action, payload});
    return {success: false, message: 'Could not create site.', output: 'Error: executable unavailable'};
};
(async () => {
    await dashboard.addSite();
    assert.equal(calls[0].payload.agent, false);
    assert.equal(dashboard.newSite.name, 'manual');
    assert.equal(dashboard.newSite.isLoading, false);
    assert.equal(dashboard.newSite.output, 'Error: executable unavailable');
    assert.equal(dashboard.newSite.error, 'Could not create site.');
    dashboard.apiPost = async () => ({success: true, size_bytes: 128});
    await dashboard.addSite();
    assert.equal(dashboard.newSite.error, '');
    assert.equal(dashboard.newSite.output, '');
    assert.equal(dashboard.sites[0].name, 'manual');
    assert.equal(dashboard.adding, false);
})().catch(error => { console.error(error); process.exitCode = 1; });
JS
fi

# --- listing exposes agent_ready; prepare_agent action exists ---------------
list_out=$(curl -fsS "$base/api.php?action=list_sites")
grep -q '"agent_ready":false' <<<"$list_out" || fail "list_sites did not expose agent_ready: $list_out"
grep -q "case 'prepare_agent'" "$GUI_DIR/api.php" || fail "api.php lacks the prepare_agent action"

# --- index.php carries the hash-routed detail view, components panel and token ---
grep -q '#/site/' "$GUI_DIR/index.php" || fail "index.php lacks the per-site hash route"
grep -q 'const CSRF_TOKEN' "$GUI_DIR/index.php" || fail "index.php did not expose the CSRF token"
grep -q 'loadSiteInfo' "$GUI_DIR/index.php" || fail "index.php lacks the on-demand site info loader"
grep -q 'componentOp' "$GUI_DIR/index.php" || fail "index.php lacks the component op handler"
grep -q 'canDelete' "$GUI_DIR/index.php" || fail "index.php lacks the invalid-action guard"
grep -q 'setToolTab' "$GUI_DIR/index.php" || fail "index.php lacks the site tools panel"
grep -q 'runConsole' "$GUI_DIR/index.php" || fail "index.php lacks the WP-CLI console"
grep -q "case 'site_users'" "$GUI_DIR/api.php" || fail "api.php lacks the site_users action"
grep -q 'loadTraffic' "$GUI_DIR/index.php" || fail "index.php lacks the traffic panel"
grep -q "case 'site_logs'" "$GUI_DIR/api.php" || fail "api.php lacks the site_logs action"
grep -q 'openMail' "$GUI_DIR/index.php" || fail "index.php lacks the mail inbox"
grep -q "case 'mail_messages'" "$GUI_DIR/api.php" || fail "api.php lacks the mail_messages action"
grep -q 'loadSnapshots' "$GUI_DIR/index.php" || fail "index.php lacks the backups panel"
grep -q "case 'job_status'" "$GUI_DIR/api.php" || fail "api.php lacks the job_status action"
grep -q 'download_snapshot' "$GUI_DIR/api.php" || fail "api.php lacks the snapshot download"

# --- A public source address is rejected by the PHP guard ---
API_FILE="$GUI_DIR/api.php" HOME="$HOME" php -r '
$_SERVER["REQUEST_METHOD"]="GET"; $_SERVER["REMOTE_ADDR"]="203.0.113.5";
$_GET["action"]="list_sites";
include getenv("API_FILE");
' > "$tmpdir/guard.out" 2>/dev/null || true
grep -q 'only on the machine running Plak' "$tmpdir/guard.out" || fail "api.php did not block a public source address"

# --- A Tailscale CGNAT address is allowed by the PHP guard ---
API_FILE="$GUI_DIR/api.php" HOME="$HOME" php -r '
$_SERVER["REQUEST_METHOD"]="GET"; $_SERVER["REMOTE_ADDR"]="100.101.102.103";
$_GET["action"]="list_sites";
include getenv("API_FILE");
' > "$tmpdir/tailnet.out" 2>/dev/null || true
grep -q '"success"' "$tmpdir/tailnet.out" && fail "tailnet address should not be treated as local"
grep -q 'only on the machine running Plak' "$tmpdir/tailnet.out" && fail "tailnet address was incorrectly blocked"

# --- Caddyfile generator restricts admin hosts to the local machine ---
grep -q 'remote_ip 127.0.0.1 ::1' plak.sh || fail "Caddyfile generator lacks the local-only matcher"
grep -q 'This answers only on the machine running Plak' plak.sh || fail "admin hosts lack the 403 response"
grep -q 'remote_ip private_ranges' plak.sh || fail "WSL private-range handling is missing"
grep -q "remote_ip 100.64.0.0/10 fd7a:115c:a1e0::/48 127.0.0.1 ::1" plak.sh || fail "Tailscale admin guard is missing"
grep -q 'deploy_adminer_theme' commands/site/reload || fail "reload does not refresh the Adminer theme"
grep -q 'plak-local-context' adminer-theme/adminer.js || fail "Adminer lacks the local context bar"
grep -q 'plak-has-local-bar' adminer-theme/adminer.css || fail "Adminer lacks the local context offset styles"
grep -q 'plak_lang' adminer-theme/adminer.js || fail "Adminer does not follow the local language cookie"
grep -q 'adminer_lang' shared/site/runtime || fail "Adminer entry point does not bridge the local language"

# Network mutations without an explicit scope are refused before execution.
sed -i "s|^\\\$plak_site_path = .*|\\\$plak_site_path = '$tmpdir/deleted-cellar/plak';|" "$GUI_DIR/api.php"
missing_launcher=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' \
    -H 'Content-Type: application/json' --data "{\"action\":\"add_site\",\"site_name\":\"missinglauncher\",\"csrf\":\"$token\"}" "$base/api.php")
grep -q 'Run plak reload' <<< "$missing_launcher" || fail 'missing launcher was hidden behind a generic error'
sed -i "s|^\\\$plak_site_path = .*|\\\$plak_site_path = '$tmpdir/plak-wp-stub';|" "$GUI_DIR/api.php"

printf 'subdomains\n' > "$SITES_DIR/demo.localhost/.multisite-mode"
: > "$WP_CALLS"
for action in site_plugin_op site_theme_op site_cron_run; do
    network_out=$(curl -fsS -X POST -H "$host_header" -H 'Origin: https://plak.localhost' -H 'Content-Type: application/json' --data "{\"action\":\"$action\",\"site_name\":\"demo\",\"op\":\"delete\",\"slug\":\"hello\",\"csrf\":\"$token\"}" "$base/api.php")
    grep -q 'no network' <<< "$network_out" || fail "network mutation was not refused: $network_out"
done
if grep -q 'plugin delete\|theme delete\|cron event run' "$WP_CALLS"; then fail 'network refusal changed data'; fi

# Dashboard commands keep the public launcher symlink, not a removed versioned
# target. This also allows a sourced generator to name the intended CLI.
mkdir -p "$tmpdir/launcher-bin"
cp "$tmpdir/plak-stub" "$tmpdir/launcher-v1"
cp "$tmpdir/plak-stub" "$tmpdir/launcher-v2"
ln -s "$tmpdir/launcher-v1" "$tmpdir/launcher-bin/plak"
GUI_DIR="$tmpdir/launcher-gui" PLAK_SITE_CMD="$tmpdir/launcher-bin/plak" create_gui_file >/dev/null
grep -q "plak_site_path = '$tmpdir/launcher-bin/plak'" "$tmpdir/launcher-gui/api.php" || fail 'dashboard embedded a versioned executable target'
ln -sfn "$tmpdir/launcher-v2" "$tmpdir/launcher-bin/plak"
rm "$tmpdir/launcher-v1"
[ -x "$tmpdir/launcher-bin/plak" ] || fail 'public launcher stopped working after simulated upgrade'
echo "Dashboard regression tests passed."

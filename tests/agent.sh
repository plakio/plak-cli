#!/usr/bin/env bash

# Hermetic regression tests for `plak add --agent` and `plak agent`: plugin
# download/activation, Application Password rotation, wp-mcp registration and
# ability verification, using fakes so no real site, plugin or network is used.
# shellcheck disable=SC2016,SC1091 # Literal shell fixtures; runtime is compiled separately.
set -euo pipefail
ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT_DIR"
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
export HOME="$tmpdir/home with spaces"
mkdir -p "$HOME/.local/bin" "$HOME/Plak/Sites" "$tmpdir/plugins" "$tmpdir/passwords"
# Keep the harness hermetic: a system wp-mcp (e.g. Homebrew) must not satisfy
# `command -v` and skip the installer path under test.
export PATH="$HOME/.local/bin:/usr/bin:/bin"
# Hermetic: never let the prelude add a real Homebrew/Linuxbrew dir, or a
# system wp-mcp/gum would shadow the fakes below.
export PLAK_NO_PATH_PRELUDE=1
export PLAK_TERMINAL_LINKS=0
export WP_LOG="$tmpdir/wp-log" WPMCP_LOG="$tmpdir/wpmcp-log" WPMCP_ENV_LOG="$tmpdir/wpmcp-env"
export CURL_LOG="$tmpdir/curl-log" TEST_PLUGINS="$tmpdir/plugins" TEST_PASSWORDS="$tmpdir/passwords/passwords"
export MYSQL_LOG="$tmpdir/mysql-log" PLAK_WPMCP_BIN_DIR="$HOME/.local/bin"
export TEST_PERMALINK="$tmpdir/permalink" TEST_WPMCP_OPTIONS="$tmpdir/wpmcp-options"

fail() { echo "Agent regression failed: $*" >&2; exit 1; }

printf '#!/usr/bin/env php\n<?php\n' > "$HOME/.local/bin/wp"
chmod +x "$HOME/.local/bin/wp"

cat > "$HOME/.local/bin/frankenphp" <<'FRANK'
#!/usr/bin/env bash
set -euo pipefail
[ "${1:-}" = php-cli ] || exit 90
shift
if [ "${1:-}" = "-r" ]; then
    case "${PLAK_AGENT_ZIP_PATH:-}" in
        *wp-mcp*) echo wp-mcp ;;
        *html-editor*) echo html-editor ;;
        *) exit 1 ;;
    esac
    exit 0
fi
shift # drop the wp path
printf '%s\n' "$*" >> "$WP_LOG"
case "${1:-}" in
    core)
        case "${2:-}" in
            download)
                mkdir -p wp-includes
                printf '<?php\n' > wp-includes/version.php
                printf '<?php\n' > wp-settings.php
                ;;
            install) touch .installed ;;
            is-installed) test -f .installed ;;
        esac
        ;;
    config)
        [ "${2:-}" = create ] && { printf '<?php\n' > wp-config.php; cat >> wp-config.php; }
        ;;
    option)
        case "${2:-}" in
            get)
                if [ "${3:-}" = permalink_structure ] && [ -f "$TEST_PERMALINK" ]; then
                    cat "$TEST_PERMALINK"
                fi
                ;;
            update)
                if [ "${3:-}" = permalink_structure ]; then
                    printf '%s' "$4" > "$TEST_PERMALINK"
                elif [ "${3:-}" = wp_mcp_ai_abilities_enabled ] || [ "${3:-}" = wp_mcp_ai_abilities_domain ]; then
                    printf '%s=%s\n' "$3" "$4" >> "$TEST_WPMCP_OPTIONS"
                fi
                ;;
        esac
        ;;
    rewrite) ;; # flush
    plugin)
        case "${2:-}" in
            delete) ;;
            install)
                touch "$TEST_PLUGINS/$(basename "$3" .zip)"
                exit "${PLUGIN_INSTALL_RC:-0}"
                ;;
            is-active) test -f "$TEST_PLUGINS/$3" ;;
        esac
        ;;
    user)
        case "${2:-}" in
            login) echo 'https://agent.localhost/wp-login.php?token=one-time' ;;
            application-password)
                case "${3:-}" in
                    list)
                        echo 'uuid,name'
                        [ -f "$TEST_PASSWORDS" ] && cat "$TEST_PASSWORDS"
                        ;;
                    create)
                        uuid="uuid-$$-$RANDOM"
                        # Mirror WP-CLI: CSV double-quotes values with spaces.
                        printf '%s,"%s"\n' "$uuid" "$5" >> "$TEST_PASSWORDS"
                        echo "app-pass-$uuid"
                        ;;
                    delete)
                        if [ -f "$TEST_PASSWORDS" ]; then
                            grep -v "^$5," "$TEST_PASSWORDS" > "$TEST_PASSWORDS.tmp" || true
                            mv "$TEST_PASSWORDS.tmp" "$TEST_PASSWORDS"
                        fi
                        ;;
                esac
                ;;
        esac
        ;;
esac
FRANK

cat > "$HOME/.local/bin/wp-mcp" <<'WPMCP'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$WPMCP_LOG"
printf 'user=%s\npass=%s\n' "${WPMCP_USERNAME:-}" "${WPMCP_PASSWORD:-}" >> "$WPMCP_ENV_LOG"
case "$*" in
    *discover*)
        [ "${WPMCP_DISCOVER_RC:-0}" = 0 ] || exit 1
        echo '{"ok":true,"data":{"abilities":[]}}'
        ;;
    *"auth login"*)
        [ "${WPMCP_LOGIN_RC:-0}" = 0 ] || exit 1
        echo '{"ok":true,"data":{"name":"x"}}'
        ;;
esac
exit 0
WPMCP

cat > "$HOME/.local/bin/curl" <<'CURL'
#!/usr/bin/env bash
set -euo pipefail
out="" url="" ua=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --output|-o) out="$2"; shift 2 ;;
        --user-agent) ua="$2"; shift 2 ;;
        -*) shift ;;
        *) url="$1"; shift ;;
    esac
done
printf '%s\t%s\n' "$ua" "$url" >> "$CURL_LOG"
if [ -n "$out" ] && [ "$out" != /dev/null ]; then
    if [ "${CURL_BLOCK_PAGE:-0}" = 1 ]; then
        printf '<html>firewall</html>' > "$out"
    else
        printf 'PK\003\004 fake plugin archive' > "$out"
    fi
fi
exit 0
CURL

cat > "$HOME/.local/bin/mysql" <<'MYSQL'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$MYSQL_LOG"
exit 0
MYSQL

cat > "$HOME/.local/bin/gum" <<'GUM'
#!/usr/bin/env bash
printf '%s\n' "$*"
GUM
for bin in mariadb mailpit jq; do
    printf '#!/usr/bin/env bash\nexit 0\n' > "$HOME/.local/bin/$bin"
done
chmod +x "$HOME/.local/bin/"*

cat > "$HOME/Plak/config" <<'CONFIG'
DB_USER='plak_test'
DB_PASSWORD='test-only'
DB_HOST='127.0.0.1'
DB_PORT='3306'
HTTPS_PORT='443'
CONFIG

# --- direct module tests ----------------------------------------------------
set --
source ./plak.sh >/dev/null 2>&1 || true
# plak.sh prepends system bin dirs; restore the hermetic order so the fakes win.
export PATH="$HOME/.local/bin:/usr/bin:/bin"

site_dir="$SITES_DIR/agent.localhost"
mkdir -p "$site_dir/public"
printf '<?php\n' > "$site_dir/public/wp-config.php"

# A firewall block page served with HTTP 200 must never reach WP-CLI.
: > "$CURL_LOG"
if CURL_BLOCK_PAGE=1 plak_agent_download_plugin "https://downloads.plak.io/wp-mcp-latest.zip" "$tmpdir/blocked.zip" >/dev/null 2>&1; then
    fail 'accepted an HTML block page as a plugin ZIP'
fi
[ ! -e "$tmpdir/blocked.zip" ] || fail 'left a rejected download behind'
grep -q 'PlakCLI/' "$CURL_LOG" || fail 'download did not send the PlakCLI User-Agent'

# Full preparation with fakes.
: > "$WPMCP_LOG"; : > "$WPMCP_ENV_LOG"; : > "$TEST_PASSWORDS"
plak_agent_prepare agent >"$tmpdir/prep.out" 2>"$tmpdir/prep.err" || fail "prepare failed: $(cat "$tmpdir/prep.err")"
[ -f "$TEST_PLUGINS/wp-mcp" ] || fail 'wp-mcp plugin was not installed'
[ -f "$TEST_PLUGINS/html-editor" ] || fail 'html-editor plugin was not installed'
grep -q -- '--json auth login' "$WPMCP_LOG" || fail 'wp-mcp auth login was not called'
grep -q -- '--name agent' "$WPMCP_LOG" || fail 'wp-mcp profile was not named after the site'
grep -q -- '--site agent discover' "$WPMCP_LOG" || fail 'abilities were not verified'
[ "$(cat "$TEST_PERMALINK")" = '/%postname%/' ] || fail 'pretty permalinks were not enabled for the REST API'
grep -q '^wp_mcp_ai_abilities_enabled=1$' "$TEST_WPMCP_OPTIONS" || fail 'WP-MCP abilities were not enabled'
grep -q '^wp_mcp_ai_abilities_domain=agent.localhost$' "$TEST_WPMCP_OPTIONS" || fail 'WP-MCP domain lock was not set'
grep -q '^user=admin$' "$WPMCP_ENV_LOG" || fail 'registration did not pass the WordPress user'
grep -q '^pass=app-pass-' "$WPMCP_ENV_LOG" || fail 'registration did not pass the password via the environment'
if grep -q 'app-pass-' "$WPMCP_LOG"; then fail 'the password leaked into argv'; fi

# Retry is idempotent: the previous password is revoked, not accumulated.
plak_agent_prepare agent >/dev/null 2>&1 || fail 'second prepare failed'
passwords=$(grep -c 'Plak CLI (agent)' "$TEST_PASSWORDS" || true)
[ "$passwords" = 1 ] || fail "expected exactly one password after retry, got $passwords"

# A failed registration must not leave an orphan credential behind.
: > "$TEST_PASSWORDS"
if WPMCP_LOGIN_RC=1 plak_agent_prepare agent >/dev/null 2>&1; then fail 'prepare ignored a registration failure'; fi
if [ -s "$TEST_PASSWORDS" ]; then fail 'left an orphan Application Password after failed registration'; fi

# A failed ability discovery is reported as failure, not success.
if WPMCP_DISCOVER_RC=1 plak_agent_prepare agent >/dev/null 2>&1; then fail 'prepare ignored a discovery failure'; fi

# --- Homebrew-on-Linux CA trust (CLI-34) ------------------------------------
# When the system bundle carries a Caddy local authority, wp-mcp calls must
# receive SSL_CERT_FILE/CURL_CA_BUNDLE so Homebrew's curl trusts the local site.
fake_bundle="$tmpdir/ca-certificates.crt"
printf -- '-----BEGIN CERTIFICATE-----\nCaddy Local Authority - 2026 ECC Root\n-----END CERTIFICATE-----\n' > "$fake_bundle"

: > "$WPMCP_ENV_LOG"
cat > "$HOME/.local/bin/wp-mcp" <<'WPMCP_CA'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$WPMCP_LOG"
printf 'ssl=%s\ncurl_ca=%s\n' "${SSL_CERT_FILE:-}" "${CURL_CA_BUNDLE:-}" >> "$WPMCP_ENV_LOG"
case "$*" in
    *discover*)
        [ "${WPMCP_DISCOVER_RC:-0}" = 0 ] || exit 1
        echo '{"ok":true,"data":{"abilities":[]}}'
        ;;
    *"auth login"*)
        if [ "${WPMCP_LOGIN_RC:-0}" != 0 ]; then
            echo 'curl: (60) SSL certificate problem: unable to get local issuer certificate' >&2
            exit 60
        fi
        echo '{"ok":true,"data":{"name":"x"}}'
        ;;
esac
exit 0
WPMCP_CA
chmod +x "$HOME/.local/bin/wp-mcp"

PLAK_AGENT_CA_BUNDLE="$fake_bundle" plak_agent_prepare agent >/dev/null 2>&1 \
    || fail 'prepare failed with the Caddy CA bundle available'
grep -q "^ssl=$fake_bundle$" "$WPMCP_ENV_LOG" || fail 'SSL_CERT_FILE was not exported to wp-mcp'
grep -q "^curl_ca=$fake_bundle$" "$WPMCP_ENV_LOG" || fail 'CURL_CA_BUNDLE was not exported to wp-mcp'

# Without a Caddy entry in the bundle, no override is injected.
plain_bundle="$tmpdir/plain-ca.crt"
printf -- '-----BEGIN CERTIFICATE-----\nSome Other Root\n-----END CERTIFICATE-----\n' > "$plain_bundle"
: > "$WPMCP_ENV_LOG"
PLAK_AGENT_CA_BUNDLE="$plain_bundle" plak_agent_prepare agent >/dev/null 2>&1 \
    || fail 'prepare failed without a Caddy CA bundle'
if grep -q "^ssl=." "$WPMCP_ENV_LOG"; then
    fail 'SSL_CERT_FILE was exported without a Caddy entry in the bundle'
fi

# A registration error is surfaced, not swallowed.
: > "$TEST_PASSWORDS"
if WPMCP_LOGIN_RC=1 plak_agent_prepare agent >"$tmpdir/reg.out" 2>"$tmpdir/reg.err"; then
    fail 'prepare ignored a registration failure with output'
fi
grep -qi 'curl: (60)\|SSL certificate problem' "$tmpdir/reg.err" \
    || grep -qi 'Could not register' "$tmpdir/reg.err" \
    || fail 'registration failure did not produce a visible error'

# restore the standard wp-mcp fake for later tests
cat > "$HOME/.local/bin/wp-mcp" <<'WPMCP'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$WPMCP_LOG"
printf 'user=%s\npass=%s\n' "${WPMCP_USERNAME:-}" "${WPMCP_PASSWORD:-}" >> "$WPMCP_ENV_LOG"
case "$*" in
    *discover*)
        [ "${WPMCP_DISCOVER_RC:-0}" = 0 ] || exit 1
        echo '{"ok":true,"data":{"abilities":[]}}'
        ;;
    *"auth login"*)
        [ "${WPMCP_LOGIN_RC:-0}" = 0 ] || exit 1
        echo '{"ok":true,"data":{"name":"x"}}'
        ;;
esac
exit 0
WPMCP
chmod +x "$HOME/.local/bin/wp-mcp"

# --- router tests -----------------------------------------------------------
if ./plak.sh add bad --agent --static >/dev/null 2>&1; then fail 'accepted --agent with --static'; fi

./plak.sh add agentlive --agent --no-reload >"$tmpdir/add.out" 2>"$tmpdir/add.err" || fail "add --agent failed: $(cat "$tmpdir/add.err")"
[ -f "$TEST_PLUGINS/wp-mcp" ] || fail 'add --agent did not install wp-mcp'
grep -q 'Agent ready' "$tmpdir/add.out" || fail 'add --agent did not report readiness'

# --- agent-ready is the default when wp-mcp-cli is available (CLI-33) --------
rm -f "$TEST_PLUGINS/wp-mcp" "$TEST_PLUGINS/html-editor"
./plak.sh add autodefault --no-reload >"$tmpdir/auto.out" 2>"$tmpdir/auto.err" || fail "add without --agent failed: $(cat "$tmpdir/auto.err")"
[ -f "$TEST_PLUGINS/wp-mcp" ] || fail 'default add did not prepare WP-MCP'
grep -q 'Agent ready' "$tmpdir/auto.out" || fail 'default add did not report readiness'
[ -f "$SITES_DIR/autodefault.localhost/agent-ready" ] || fail 'default add did not record the agent-ready marker'

# --- --no-agent opts out -----------------------------------------------------
rm -f "$TEST_PLUGINS/wp-mcp" "$TEST_PLUGINS/html-editor"
./plak.sh add noagent --no-agent --no-reload >"$tmpdir/noagent.out" 2>"$tmpdir/noagent.err" || fail "add --no-agent failed: $(cat "$tmpdir/noagent.err")"
[ ! -f "$TEST_PLUGINS/wp-mcp" ] || fail '--no-agent still installed WP-MCP'
[ ! -f "$SITES_DIR/noagent.localhost/agent-ready" ] || fail '--no-agent recorded an agent-ready marker'

# --- without wp-mcp installed, add must not attempt preparation --------------
mv "$HOME/.local/bin/wp-mcp" "$tmpdir/wp-mcp.hidden"
hash -r
./plak.sh add nomcp --no-reload >"$tmpdir/nomcp.out" 2>"$tmpdir/nomcp.err" || fail "add without wp-mcp failed: $(cat "$tmpdir/nomcp.err")"
grep -q 'created successfully' "$tmpdir/nomcp.out" || fail 'add without wp-mcp did not succeed'
grep -q 'Agent ready' "$tmpdir/nomcp.out" && fail 'add claimed agent readiness without wp-mcp'
mv "$tmpdir/wp-mcp.hidden" "$HOME/.local/bin/wp-mcp"
hash -r

# --- agent-ready state is discoverable --------------------------------------
# The marker files drive both `plak list` and the dashboard listing.
[ -f "$SITES_DIR/autodefault.localhost/agent-ready" ] || fail 'agent-ready marker missing for the default add'
[ -f "$SITES_DIR/agentlive.localhost/agent-ready" ] || fail 'agent-ready marker missing for add --agent'
[ ! -f "$SITES_DIR/noagent.localhost/agent-ready" ] || fail 'agent-ready marker present for add --no-agent'
# The listing exposes the field derived from that marker.
grep -q '"agent_ready" => file_exists' commands/site/list || fail 'plak list does not expose agent_ready'
grep -q "'agent_ready' => file_exists" shared/site/runtime || fail 'dashboard list does not expose agent_ready'

# A failed preparation keeps the created site and tells the agent how to retry.
rm -f "$TEST_PLUGINS/wp-mcp" "$TEST_PLUGINS/html-editor"
if CURL_BLOCK_PAGE=1 ./plak.sh add agentfail --agent --no-reload >"$tmpdir/fail.out" 2>"$tmpdir/fail.err"; then
    fail 'add --agent reported success on a blocked download'
fi
[ -f "$SITES_DIR/agentfail.localhost/public/wp-config.php" ] || fail 'removed the WordPress site after an agent failure'
grep -q 'plak agent agentfail' "$tmpdir/fail.err" || fail 'missing retry guidance after agent failure'

./plak.sh agent agent --json >"$tmpdir/agent.json" 2>/dev/null || fail 'plak agent --json failed'
grep -q '"success":true' "$tmpdir/agent.json" || fail 'plak agent --json did not emit a success envelope'
grep -q '"profile":"agent"' "$tmpdir/agent.json" || fail 'plak agent --json missing profile'

# --- CLI installer ----------------------------------------------------------
rm -f "$HOME/.local/bin/wp-mcp"
hash -r
if ! plak_agent_install_cli >/dev/null 2>&1; then fail 'could not install wp-mcp-cli'; fi
[ -x "$HOME/.local/bin/wp-mcp" ] || fail 'wp-mcp was not installed to a PATH directory'
grep -q 'wp-mcp-cli/v0.1.9/wp-mcp.sh' "$CURL_LOG" || fail 'wp-mcp install was not pinned to a release'

# --- skill companion: delegate to wp-mcp-cli when present -------------------
cat > "$HOME/.local/bin/wp-mcp" <<'WPMCP'
#!/usr/bin/env bash
set -euo pipefail
printf 'skill %s\n' "$*" >> "$WPMCP_LOG"
exit 0
WPMCP
chmod +x "$HOME/.local/bin/wp-mcp"
: > "$WPMCP_LOG"
./plak.sh skill install --no-windows >/dev/null 2>&1 || fail 'skill install failed'
grep -q 'skill install global' "$WPMCP_LOG" || fail 'wp-mcp companion skill was not delegated for the global target'
[ -f "$HOME/.agents/skills/plak-cli/SKILL.md" ] || fail 'global Plak skill file missing'
[ ! -e "$HOME/.config/opencode/skills/plak-cli/SKILL.md" ] || fail 'skill install wrote to a concrete target path'

# --- skill companion: pinned fallback download when wp-mcp is absent --------
rm -f "$HOME/.local/bin/wp-mcp"
hash -r
: > "$CURL_LOG"
./plak.sh skill install --no-windows >/dev/null 2>&1 || fail 'skill install fallback failed'
[ -f "$HOME/.agents/skills/wp-mcp/SKILL.md" ] || fail 'wp-mcp skill fallback file missing'
grep -q 'wp-mcp-cli/v0.1.9/skills/wp-mcp/SKILL.md' "$CURL_LOG" || fail 'wp-mcp skill fallback was not pinned to a release'
[ ! -e "$HOME/.config/opencode/skills/wp-mcp/SKILL.md" ] || fail 'fallback wrote to a concrete target path'

# --- skill companion: --no-companion installs only the Plak skill -----------
rm -f "$HOME/.agents/skills/wp-mcp/SKILL.md"
: > "$WPMCP_LOG"
./plak.sh skill install --no-windows --no-companion >/dev/null 2>&1 || fail 'skill install --no-companion failed'
[ -f "$HOME/.agents/skills/plak-cli/SKILL.md" ] || fail 'skill install --no-companion skipped the Plak skill'
[ ! -e "$HOME/.agents/skills/wp-mcp/SKILL.md" ] || fail '--no-companion still installed the wp-mcp companion'
[ ! -s "$WPMCP_LOG" ] || fail '--no-companion delegated to wp-mcp-cli'

# --- legacy global argument still works; concrete targets are rejected -----
./plak.sh skill install --no-windows --no-companion global >/dev/null 2>&1 \
    || fail 'legacy global skill argument was rejected'
if ./plak.sh skill install --no-windows opencode >/dev/null 2>&1; then
    fail 'concrete skill target was accepted'
fi

echo 'Agent regression tests passed.'

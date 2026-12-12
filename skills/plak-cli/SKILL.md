---
name: plak-cli
description: "Use when working with Plak CLI: local WordPress/static sites, the https://plak.localhost dashboard, install/status/service workflows, database backups, pull/push migrations, /etc/hosts entries, SSH remotes with site bindings, SSH keys, Plak Connect and personal or shared panel sites/servers/sandboxes (--account), server offers and purchase requests, lookup.plak.io WHOIS/DNS/audits, sandbox.plak.io disposable sites (public 24h or panel-linked), or Plak release/Homebrew maintenance."
---

# Plak CLI

Use Plak for local developer workflows around:

- Local WordPress and static sites served by FrankenPHP/Caddy.
- The Plak dashboard at `https://plak.localhost`.
- Adminer at `https://db.plak.localhost` and Mailpit at `https://mail.plak.localhost`.
- SSH remotes (with optional site bindings for push/pull), `/etc/hosts` entries, and SSH keys.
- Public `lookup.plak.io` WHOIS/DNS/email/zone lookups and audits.
- `sandbox.plak.io` disposable sites: public 24h without an account, or panel-linked with extended durations and sync (no delete).
- Plak CLI development, tests, releases, and Homebrew tap maintenance.

## Key Rules

- Keep existing `remote`, `hosts`, and `sshkey` behavior intact when changing site features.
- Do not edit the Homebrew formula manually before a release artifact exists.
- CLI releases are the source of truth; the Homebrew tap only references released artifacts.
- Plak uses FrankenPHP as the Caddy server. Do not install or require a separate `caddy` binary unless the user explicitly asks.
- Plak site state lives under `~/Plak`; sites live under `~/Plak/Sites`.
- The compiled distributable is `plak.sh`; source files are `main`, `shared/`, and `commands/`.
- Panel purchases only create a request; the account holder approves/pays in the browser. In a shared account (`--account ID`) the invited member requests and the organization owner approves/pays in the panel. Never approve or pay, open a Polar checkout with agent credentials, ask for card data, or treat `--yes` as financial approval.
- `--account ID` is explicit and never inferred. It uses `/api/v1/accounts/{id}`; without it the personal workspace is kept. Discover ids with `plak panel accounts` (global read, `user:read`) instead of guessing. A `403`, `404` or unsupported shared route stops the command, and must never be retried in another account or the personal workspace.
- On current panels, pairing defaults to `user:read` + `ssh:authorize` + `sandboxes:read`/`sandboxes:write`. `plak connect --billing` requests `billing:request`; the panel/holder can deny it. Verify `billing_granted` before claiming the machine can buy, and use `plak connect status` to check the granted scopes.
- Never expose tokens, idempotency keys, Polar/checkout/customer-portal URLs in output, logs or commits. A paid-server deletion is scheduled for the end of the paid period, not immediate.
- `plak lookup` uses the public `lookup.plak.io` API without auth. Domains are sent to that service and are subject to its IP rate limits; never send credentials. On `429`, honor `Retry-After`.
- `plak sandbox` uses the public Sandbox API for 24h sites without an account or token. When connected, it uses the panel API so the sandbox appears in the panel, supports extended durations, and can sync offline/imported records. A sandbox UUID (`/s/<uuid>`) is an access link: anyone with it can see the credentials. The CLI stores only site metadata locally, never WordPress/database passwords. There is no CLI delete; sites expire and the admin cleans them up. Panel-linked sandboxes need `sandboxes:read`/`sandboxes:write` (pairing grants them by default).

## Installation

If Plak CLI is not installed, use:

```bash
# Via curl (macOS/Linux/WSL), interactive: asks before installing the stack
curl -fsSL https://plak.sh/install | bash

# Non-interactive (agents/CI): CLI + local stack, installs Homebrew on macOS
curl -fsSL https://plak.sh/install | PLAK_YES=1 bash

# CLI only, without the local stack
curl -fsSL https://plak.sh/install | PLAK_YES=1 PLAK_CLI_ONLY=1 bash

# Via Homebrew (macOS)
brew install plakio/tap/plak-cli
```

For `plak connect --billing` and the panel purchase flow, use Plak **0.4.90 or
newer**. The full local stack is required for `plak add`, local WordPress and
static sites; use `PLAK_CLI_ONLY=1` only when the user does not want local
sites.

`PLAK_YES=1` installs Homebrew on macOS when needed and persists its
`shellenv` for new shells. It may still need a sudo password. Run it in a
terminal or configure passwordless sudo for the agent; do not store the
password in the agent configuration. On Windows, run the command inside WSL
with systemd enabled.

The universal installer and `plak update` install/refresh the `global` skill
automatically at `~/.agents/skills/plak-cli/SKILL.md` (set
`PLAK_INSTALL_SKILL=0` to opt out). On Windows, install with the bootstrapper
`irm https://plak.sh/install.ps1 | iex` in PowerShell; it runs the universal
installer inside Ubuntu/WSL and refreshes the global skill there and in the
Windows user profile. For a direct Homebrew install/upgrade, run
`plak skill install global` afterwards (the formula caveat says so).

Install this skill for supported agents:

```bash
plak skill install [--no-windows] [--no-companion] [codex|claude-code|opencode|hermes|pi|global|all]
```

On WSL, this also installs into the Windows user profile for `codex`,
`claude-code`, `opencode`, and `global`, so native Windows agents can discover
it. Use `--no-windows` to install only in WSL. Hermes and Pi are installed only
in WSL because their Windows discovery paths are not verified.

Hermes installs to `~/.hermes/skills/plak-cli/SKILL.md`.

## Agent-friendly interface

The CLI is designed for non-interactive use by AI agents. No TTY is required when all values are passed via flags or positional args.

**Global flags** (can appear before the command or after the action):

- `--quiet` / `-q` — suppress success messages on STDOUT. Errors still go to STDERR.
- `--json` — force JSON output for commands that support it.
- `--help` / `-h` — show help. Must come after the command name.

Exception: `plak wp <site> <args...>` passes everything after the site name
unchanged to WP-CLI, including its flags. It preserves stdin, stdout, stderr and
WP-CLI's exit code. Use `plak wp --help` for Plak's wrapper help.

**Error handling**:

- Exit codes: `0` = success, `1` = usage/config or terminal purchase failure, `2` = not found, `3` = binding/integrity error, purchase timeout/ambiguous status, or a Lookup audit still running at the deadline.
- Errors go to STDERR; data goes to STDOUT. Use `data=$(plak ... 2>/dev/null)` to capture only data.
- When a TTY is unavailable AND a confirmation prompt is needed, the command exits with a clear error telling you which flag to pass (`--yes`, `--force`, etc.) — it does **not** auto-confirm.

**External dependencies** that must be in `PATH` (verify with `plak --json status`):

- `gum`, `frankenphp`, `mariadb`/`mysql`, `ssh`, `ssh-keygen` — for core workflows.
- `cloudflared` — only for `plak share`; pass `--no-install` to fail fast if missing.
- `tailscale` — only for `plak tailscale`; auto-detected when present.
- `sudo` (or root) — required for `/etc/hosts` writes and service start/stop on Linux.

## Common Commands

```bash
plak --json status         # inspect dependencies and services
plak health php            # embedded CLI/web PHP + PHP2Shell security floor
plak --json version        # {name, version}
plak install --yes         # non-interactive install (auto-accept defaults)
plak enable
plak disable
plak reload
plak --quiet version       # suppress output for scripts
```

## Sites

```bash
plak add <name> [--static] [--agent] [--no-reload]
plak delete <name> [--force|--yes] [--no-reload]
plak rename <old-name> <new-name>
plak list [--totals] [--json]
plak login <site> [<user>] [--raw]    # --raw prints only the URL
plak wp <site> <wp-cli arguments...> # uses the same PHP runtime as the web
plak path <site>
plak url <site>
plak edit <site> [--print-url] [--no-open]
plak log [site] [-f]
```

`--static` creates a static site with the default HTML starter at
`public/index.html`. It has no database and no WordPress files.

Use `--static` for a new static HTML site. `--plain` and `--html` are not valid
flags.

Static sites show a local **Edit** launcher on the page; `plak edit <site>`
opens it directly. The editor edits text inline (bold, italic, underline),
images (URL, alt, upload to `public/uploads/` or drop a file onto an existing
image), links (href and target) and raw HTML, with undo/redo, SHA conflict
checks and backups. It lives in Plak's app directory, not in `public/`, and is
never part of the published site.

Use `plak wp <site> plugin list --format=json` or
`plak wp <site> option get siteurl` from any directory. New WordPress sites are
marked `WP_ENVIRONMENT_TYPE=local`; failed provisioning removes only resources
created by that attempt. A reload-only failure keeps the completed site for retry.

## Creating a site for the user

When the user asks you to create a site, never guess its name or its type.
Ask these two questions first, in this order, unless the user already answered
them:

1. What should the site be called?
2. Should it be a static HTML site or a WordPress site?

Then create it with the matching flag:

| Type | Command |
| --- | --- |
| Static HTML | `plak add <name> --static` |
| WordPress | `plak add <name> --agent` |

- `--static` creates a static site with `public/index.html`; it has no database
  and no WordPress files.
- `--agent` explicitly prepares a WordPress site for an agent: it installs and
  activates WP-MCP and HTML Editor, enables WP-MCP abilities, mints an
  Application Password, and registers the site in `wp-mcp-cli`. If preparation
  fails after creation, repair it with `plak agent <name>` (idempotent).
- `--agent` cannot be combined with `--static`. `--plain` and `--html` are not
  valid flags.

Do not create a WordPress site just because the user did not name a type; ask.

After creating the site, report:

- the site URL: `plak url <name>`
- for WordPress, the login URL: `plak login <name> --raw`
- the dashboard: `https://plak.localhost`

## Agent-ready sites (WP-MCP)

**When you create a WordPress site for yourself, always pass `--agent`** unless
the user explicitly asked for a WordPress site without agent preparation:

```bash
plak add mysite --agent
```

`--agent` creates the site and then installs and activates the **WP-MCP** and
**HTML Editor** plugins, sets a standard permalink structure and enables WP-MCP's
abilities (locked to the site's host) so its REST API works, mints a scoped
WordPress Application Password, registers the site with `wp-mcp-cli` under a
profile named after the site, and verifies that WP-MCP abilities are discoverable.
It cannot be combined with `--static`.

Once ready, drive the site through wp-mcp instead of guessing at REST calls:

```bash
wp-mcp --site mysite --json discover
wp-mcp --site mysite describe wp-mcp/list-directory
wp-mcp --site mysite run wp-mcp/list-directory --input '{"path":"/"}'
```

`plak install` installs `wp-mcp-cli` (and `jq`) alongside Plak. `plak skill install`
also installs the official wp-mcp skill for the selected agents.

If preparation fails after the site is created, the WordPress site is kept; repair
it (idempotently) with:

```bash
plak agent mysite          # re-installs plugins, rotates the password, re-verifies
plak agent mysite --json   # single JSON envelope on stdout
```

## Databases and migration

```bash
plak db backup
plak db list [--json]
plak pull [<site>] [--yes] [--dry-run] [--proxy-uploads]
plak push [<site>] [--yes] [--dry-run]
```

`plak push <site>` and `plak pull <site>` skip their interactive path prompt when the site has a remote binding (see **Remotes** below). Use `<site>` to skip the site picker and `--yes` to skip the overwrite confirmation.

Static sites transfer only `public/` and never a database. Static push keeps
remote-only files by default and creates a remote backup; static pull requires
an existing static site, mirrors the remote public tree, and keeps a local
backup. `--dry-run` previews either direction. `--proxy-uploads` is
WordPress-only.

## Network and config

```bash
plak ports [--http PORT] [--https PORT] [--skip-urls] [--dry-run] [--yes]
plak memory [set <value>] [--yes]
plak directive <add|update|delete|list> [site]
plak directive list [--json]
plak mappings <site> [add|remove|list] [domain] [--json]
plak proxy <add|list|delete>
plak share [<site>] [--print-url] [--no-install]   # --print-url kills the tunnel after printing
plak lan <enable|disable|status|trust> [site]
plak tailscale <enable|disable|status>
```

`plak tailscale enable` auto-detects the machine hostname via `tailscale status --json` before prompting. If detection fails and there is no TTY, the command errors with a clear message to pass the hostname explicitly.

## Remotes, hosts, and SSH keys

```bash
# Remotes (SSH hosts with optional WordPress path)
plak remote add <name> --host <host> --user <user> [--port <port>] [--path <path>] [--identity <file>|--no-identity]
plak remote edit <name> [--newname N] [--host H] [--user U] [--port P] [--path PATH] [--identity F|--no-identity]
plak remote delete <name> [--yes]
plak remote list [--managed] [--unmanaged] [--json]
plak remote connect [<name>]                  # ssh -t, cd into remote_path if set
plak remote attach <remote> <site> [--yes]    # bind remote to a Plak site
plak remote detach <site> [--yes]

# Hosts (/etc/hosts entries)
plak hosts add <ip> <domain>                  # positional, no TTY needed
plak hosts list
plak hosts delete <domain> [--yes]

# SSH keys
plak sshkey create <name> [--type ed25519|rsa|ecdsa] [--bits N] [--passphrase P] [--yes]
plak sshkey delete <name> [--yes]
plak sshkey list
plak sshkey view [<name>]

# Panel account (device flow, Botmail-style; secret never via argv)
plak connect [--billing] [--panel URL] [--dev] [--no-open] [--wait SECS] [--poll SECS] [--json]
plak connect --manual [--panel URL] [--dev] --token-stdin   # printf '%s\n' "$KEY" | plak connect --manual --token-stdin
plak connect status [--json]
plak disconnect [--yes]   # local forget only; revoke in panel Perfil > API Keys
```

**Panel connection**: `plak connect` requests a pairing and polls until you
approve it in the panel (`approve_url`, 1 click). The default pairing grants
`user:read` + `ssh:authorize`. `--billing` requests `billing:request` so the
device can request server purchases; the panel/holder still decides and can
deny it. On the approval page, keep the optional `billing:request` checkbox
checked when purchases are wanted; it is checked by default when the device
requested it.

`plak connect status --json` reports `scopes` and `billing_granted`
(`true`/`false`/`null` if the panel did not report scopes). Require
`billing_granted:true` before claiming the machine can buy; if false or null,
use `plak connect --billing` again or a manual API key with `billing:request`.
Reconnecting replaces the saved credential; a device pairing only grants
`user:read` + `ssh:authorize` (+ optional `billing:request`), so use a manual
key with `servers:write`/`sites:write` if those scopes are needed.

The credential lives in `${PLAK_HOME:-~/.plak}/connection.json` (dir `700`,
file `600`); `--json` outputs never include the secret. Never ask the user to
paste an API key into chat: they run the manual command themselves. Dev behind
Cloudflare Access needs `PLAK_CF_ACCESS_TOKEN` (service token, different from
the Plak API key).

**Panel resources (personal by default, shared with `--account`)**:
`plak panel accounts [--json]` lists the personal workspace and active shared
organizations (`id`, `name`, `role`, `personal`). It is a global read and does
not accept `--account`. Then `plak panel sites [--account ID] [--all]
[--json]`, `plak panel site <id|domain> [--account ID]`,
`plak panel servers ...`, `plak panel server <id|name> ...`. Personal uses
`/api/v1/...`; `--account` uses `/api/v1/accounts/{id}/...` for list/detail,
WordPress, site infra, server operations, permissions, deletions and
purchases. Name resolution, pagination and status polling stay in the selected
account. Never mixed with local sites (`plak list`); the saved token is never
sent to another origin. `create-server` and the legacy `providers` route have
no shared equivalent; `create-server --account` fails before any request
(offers are derived from the account catalog).
**Panel linking**: `plak panel link <panel-site> <local-site> [--account ID]`
authorizes one local public key (`ssh:authorize`), verifies SSH + WP path,
binds an SSH remote and records `.panel-link` with `account_id` for shared
links (no secrets). Shared links use the site-scoped SSH route, so they need
`sites.connection` + `sshKeys.install`, not `servers.view`. Wrong paths never
bind; SSH authorizations outlive API keys (remove in panel Servers > SSH
keys).
**Panel migration**: `plak push/pull` on linked sites revalidate the panel
destination first (account/panel/remote/site changes, revoked shared access
and invalid tokens stop with an explanation); manual remotes unchanged.
**Panel writes (Fase A)**: `providers` (legacy endpoint retired; derived
from `offers`), `delete-server`, `restart-server`, `create-site`,
`delete-site` (opt-in scopes `servers:write`/`sites:write`; async creation
is polled, never false success). `create-server` is legacy: a panel with
per-server billing answers `servers.purchase_required` and must guide to
`offers`/`buy-server`, never to a global or comped fallback.
**Panel purchases (CLI-50/51/52)**:
- `offers [--account ID] [--provider NAME] [--family KEY] [--region ID|NAME]
  [--json]` lists the catalog (free accounts can browse), grouped by offer.
  The Plak plan is `code`; `plan` is the provider technical label. Family is
  optional. Needs `user:read`; a shared catalog also needs `requests.create`.
- `buy-server --offer ID --region ID --name N [--account ID] [--os OS]
  [--database DB] [--php V] [--wait SECS] [--poll SECS] [--json] [--new]`
  creates a purchase request. Defaults are `ubuntu-24-04-lts`, `mysql` and
  `8.4`; runtime options are part of the local fingerprint. It sends only
  offer/region/name/runtime/idempotency key; never a price or Polar ID. Needs
  `billing:request`. In a shared account the member requests and the owner
  approves/pays; the receipt may be only `{id}` and `detail_url` (an API URL)
  appears only with `requests.viewOwn`. Never invent an approval URL for a
  member.
- `purchase-request <id> [--account ID] [--wait SECS] [--poll SECS] [--json]`
  polls one request without creating anything. A single timeout/refused
  connection/5xx is retried (up to 3 consecutive failures, backoff based on
  `--poll`); if it really stops, the last known status, the id and a resume
  command are kept. Shared reads need `requests.viewOwn`.
- `purchases [--account ID] [--json]` lists local records with safe fields; it
  works without a connection and never includes the token or idempotency key.
  `--account` filters to that account; personal and shared records never
  collide.
- Use `plak connect --billing` during pairing. Require `billing_granted:true`
  from `plak connect status --json`; if false/null, use a manual API key with
  `billing:request`.
- In the personal flow the CLI prints only the internal `approval_url`. Give
  it to the account holder; they approve/pay in the browser. In a shared flow
  give only the request id/detail to the member; the organization owner
  approves/pays in the panel. Never approve/pay, open a Polar checkout with
  agent credentials, ask for card data, or treat `--yes` as financial
  approval.
- `--json` includes `request_id`, `status`, `approval_url`, `detail_url`,
  `expires_at`, `created_at`, `resumed`, `approval_required`, optional
  `account_id` for shared requests, and optional `expired`,
  `timed_out`/`ambiguous`/`interrupted` flags plus `resume_command` when a
  timed-out or interrupted poll must be resumed. It never includes the token,
  idempotency key, Polar checkout URL or customer portal URL. `approval_url`
  is null in the shared flow; `detail_url` is a followable
  `/api/v1/accounts/{id}/...` URL present only with `requests.viewOwn`.
  `approval_required` is true only for
  `pending_approval`/`approved`/`checkout_open`.
- Idempotency: the key is persisted before the POST in
  `${PLAK_HOME:-$HOME/.plak}/panel-purchases.json` (dir `700`, file `600`).
  The fingerprint includes the selected account, so personal and shared
  purchases do not collide. Re-running with a known request id polls it
  without a new POST when readable; without `requests.viewOwn` it keeps the
  last local state instead of probing another account. After a timeout/503,
  re-run the same command or `purchase-request <id>`; never use a new key. A
  definitive 409/422 creates no request and marks the local attempt failed.
  Corrupt local state fails closed.
- `--new` only after a terminal/expired request. Never for `pending_approval`,
  `approved`, `checkout_open`, `paid`, `provisioning`, `submitting`,
  `manual_review` or `provisioning_unknown`.
- Statuses: `pending_approval`/`approved`/`checkout_open` need the holder;
  `paid`/`provisioning` wait; `fulfilled` is success (find the server with
  `plak panel servers`; the response has no `server_id`); `failed`/`cancelled`
  are terminal; `manual_review`/`provisioning_unknown`/unknown are ambiguous
  (exit 3): stop and check panel/support; never create another purchase.
- `expires_at` only applies to `pending_approval`/`approved`/`checkout_open`;
  expired requires explicit `--new`.
- `delete-server` on a paid server returns `deleted:false`, `scheduled:true`
  with `task_id`; it is cancellation at the end of the paid period, not
  immediate deletion. The holder cancels the subscription in the Polar portal.
- D14/D21 are manual backend operations, not agent-authorized commands.

```bash
# Browse; never buy without an explicit user request.
plak panel offers --json
plak panel buy-server --offer 12 --region 13 --name web-1 --json
plak panel buy-server --offer 12 --region 13 --name web-1 --os ubuntu-26-04-lts --database postgresql --php 8.3 --json
# Give approval_url to the holder, then poll without creating another request:
plak panel purchase-request 42 --wait 600 --poll 10 --json
# Shared account: the member requests; the owner approves/pays in the panel.
plak panel offers --account 7 --json
plak panel buy-server --account 7 --offer 12 --region 13 --name team-web --json
plak panel purchase-request 42 --account 7 --json
```
**Panel WordPress (Fase B)**: `wp-overview|wp-themes|wp-plugins`,
`wp-complete-install|wp-mark-installed|wp-install-wpcli|wp-xmlrpc`,
theme/plugin `activate|deactivate|update|install|delete`,
`wp-search-replace`, guarded `wp-cli`, `wp-set-php|wp-set-robots`.
Use `wp-complete-install --password-stdin`; `wp-set-php --json` emits one
final object after polling.
**Panel servers (Fase C)**: `service-list|service-restart|service-reload`,
`wpcli-install|wpcli-uninstall`, `php-info|php-install|php-cli-set`,
`opcache-enable|disable|refresh`, `firewall-list|add|del`,
`users-list|add|del` (`servers:write` for mutations; synchronous).
**Panel site infra (Fase D)**: `db-*|cron-*|cert-*|redirect-*|alias-*|dns-*|
authuser-*|cache-*|app-*` (`sites:write` for mutations).

**Lookup (public, no token)**:
```bash
plak lookup example.com [--deep] [--json]
plak lookup whois|dns|email|zone example.com [--json]
plak lookup health [--json]
plak lookup audit example.com --wait 600 --poll 5 [--format json|csv --output FILE]
plak lookup audit --id <job-id> --wait 600
plak lookup audit --cancel <job-id>
plak lookup convert zone.txt --provider cloudflare [--output FILE]
plak lookup diff --before old.zone --after new.zone [--csv]
```
`PLAK_LOOKUP_URL` overrides the default `https://lookup.plak.io`. The API is
rate-limited by IP; surface `429`/`Retry-After` instead of retrying blindly.
`audit` exits `3` while the job is still running; `--cancel <id>` cancels it.
Use `--json` for raw API output and never mix human messages into stdout.

**Sandbox (public 24h or panel-linked)**:
```bash
plak sandbox create <subdomain> [--email EMAIL] [--plugin NAME]... [--json]
plak sandbox create <subdomain> --duration 7d        # connected panel
plak sandbox create <subdomain> --offline            # force public 24h
plak sandbox list [--local] [--json]
plak sandbox show <subdomain|uuid> [--secrets] [--refresh] [--json]
plak sandbox open <subdomain|uuid> [--info]
plak sandbox import https://sandbox.plak.io/s/<uuid> [--sync]
plak sandbox sync [--dry-run] [--json]
plak sandbox link <sandbox> <local-site> [--json]
plak sandbox unlink <local-site> [--json]
plak sandbox links [--json]
plak pull <local-site>        # when the active target is a sandbox
plak push <local-site>        # local -> sandbox import
```
`PLAK_SANDBOX_URL` overrides the Sandbox base. Without a connection (or with
`--offline`), creation is the public 24h flow. Connected creation uses
`GET /api/v1/sandboxes/options` for allowed durations/plugins, `POST
/api/v1/sandboxes`, then polls until `active`/`failed`; the sandbox appears in
the panel. `--duration` accepts `24h`/`3d`/`7d`/`14d`/`30d` (hours or days).
`list` merges local and panel rows (`source=cli`/`panel`; `--local` skips the
panel). `sync` uploads unsynced local/imported records and is idempotent;
`import --sync` links in one step. Panel scopes are `sandboxes:read` and
`sandboxes:write` (pairing grants them by default). The UUID is an access link:
`/s/<uuid>` exposes WordPress/database credentials. The CLI stores only
metadata (never passwords) in `~/.plak/sandbox-sites.json` (schema v2, 600).
It does not delete sites; they expire and the admin cleans them up. `create`
retries a timeout once with the same idempotency key and keeps a pending key
for a later retry. `sandbox link` makes a sandbox the active target of a local
WordPress site (`.sandbox-link`, mode 600) and `plak pull <site>` / `plak push
<site>` move content over HTTPS without SSH. `sandbox unlink` removes only the
sandbox binding/remote; `sandbox links` shows active and dormant links.

**Release 0.4.94 changes**: `buy-server` accepts `--os`, `--database` and
`--php` (defaults `ubuntu-24-04-lts`, `mysql`, `8.4`; OS 22/24/26, databases
mysql/mariadb/postgresql, PHP 5.6–8.5; `none` normalizes to mysql/8.4).
Runtime options are part of the purchase fingerprint, so changing them with
the same `--name` never silently reuses a request. `wp-set-php --json` emits
one final object, and `wp-complete-install` supports `--password-stdin`.

**Remote → site bindings**: `plak remote attach <remote> <site>` writes the remote name to `~/Plak/Sites/<site>.localhost/.remote`. The `remote_path` (WordPress root or static web root) is stored in `~/.ssh/config` inside the `Host` block as `# plak-remote-path: <path>`. With a binding, `plak push <site>` and `plak pull <site>` resolve the remote automatically without prompting.

## Typical agent workflow

```bash
# Setup
plak remote add prod --host 1.2.3.4 --user ubuntu --port 22 --path public/
plak remote attach prod mysite
plak --quiet push mysite

# Inspect
plak --json status | jq '.dependencies'
plak --json list | jq '.[].name'
plak --json remote list --managed | jq '.[] | select(.path == "public/")'

# Cleanup
plak --quiet remote detach mysite --yes
plak --quiet remote delete prod --yes
```

## Development Workflow

When editing Plak CLI:

1. Read `AGENTS.md` first.
2. Prefer existing Bash module patterns.
3. Compile after source edits:

```bash
./compile.sh
```

4. Validate:

```bash
bash -n main shared/* shared/site/* commands/* commands/site/* compile.sh install.sh plak.sh
./tests/smoke.sh
```

5. Release tags trigger the automated `homebrew-tap` update; do not edit the formula manually before the tag exists.

## Troubleshooting

- If `plak list` or site commands fail with missing dependencies, run `plak install`.
- If the dashboard does not respond, run `plak status`, then `plak enable` or `plak reload`.
- If HTTPS warnings appear, run `plak trust`.
- If ports 80/443 conflict with another local dev tool, use `plak ports`.
- If you need to install Plak CLI first, see **Installation** above.
- Panel connection: use `plak connect status --json`. `billing_granted:false`
  or `null` means the machine cannot claim purchase capability; run
  `plak connect --billing` or connect a manual key with `billing:request`.
- `plak panel offers` needs `user:read`; `buy-server`/`purchase-request` need
  `billing:request`. A 403 names the missing scope.
- Shared `--account` errors are final for that command: a 403 (missing token
  scope or organization grant), 404 (not a member, revoked access, wrong id)
  or unsupported route must not be retried against another account or the
  personal workspace. Use `plak panel accounts --json` to discover valid ids.
- Purchase timeout/503: re-run the same command or `purchase-request <id>`;
  never use a new idempotency key. `manual_review`/`provisioning_unknown`:
  stop and check panel/support; do not create another purchase.
- Paid `delete-server` is scheduled for the end of the paid period; report the
  `task_id`, not immediate deletion.

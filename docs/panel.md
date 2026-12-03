# `plak panel` — personal and shared panel resources (CLI-25 / Cuentas V1)

Access the connected account's panel resources. Local sites (`plak list`)
and panel resources are never mixed: this command only talks to the saved
connection (`plak connect`: panel URL + token + identity).

Without `--account`, every command keeps the personal workspace contract.
`plak panel accounts` discovers the personal organization and every shared
organization where the token has an active membership. With `--account <id>`,
commands that have a shared equivalent use `/api/v1/accounts/{id}`.
The account is explicit: it is never inferred from a name, a previous request
or a failed personal call. A `403`, `404` or unsupported account route stops
the command; it is never retried against another account or the personal
workspace.

```bash
plak panel accounts [--json]
plak panel sites [--account ID] [--page N] [--per-page N] [--all] [--json]
plak panel site <id|domain> [--account ID] [--json]
plak panel servers [--account ID] [--page N] [--per-page N] [--all] [--json]
plak panel server <id|name> [--account ID] [--json]
```

- Pagination follows the panel (`page`, `per_page` 1–100, `--all` walks
  every page for inventories and automation). Name resolution and every
  walked page stay in the selected account.
- Selection accepts a numeric id (direct lookup) or the exact
  domain/name (searches pages, max 10).
- The saved token is never sent to another origin: `--panel/--dev` for a
  different origin is refused — reconnect with
  `plak connect --panel <url>` instead.
- Empty accounts report "No sites/servers yet" (exit 0). Revoked/expired
  tokens point at `plak connect`; blocked accounts are reported as such.
- `--json` outputs never include the secret.

`plak panel accounts` reads `GET /api/v1/accounts` with `user:read`. It
returns each organization's `id`, `name`, `role` and whether it is the
`personal` workspace; it does not expose members, resources or financial data.
Use that id for `--account` instead of guessing it.

Personal reads require `GET /api/v1/sites`, `/sites/{id}`, `/servers`,
`/servers/{id}` with `user:read`. Shared reads use
`GET /api/v1/accounts/{id}/sites`, `/sites/{site}`,
`/accounts/{id}/servers`, `/servers/{server}` plus the same membership
grants as the web panel. Foreign or revoked IDs resolve to `404` server-side,
so other accounts' resources are neither listed nor enumerable.

## Cuentas compartidas (`--account`)

The panel distinguishes the **owner** (payer) from an **invited member**.
Access is the intersection of the organization grant, the resource scope,
the profile limits and, for API calls, the token scope. `--account` selects
the organization; it does not grant permissions by itself. Members only see
what the owner granted and never inherit the personal workspace.

Supported shared equivalents:

| Area | Shared route |
| --- | --- |
| Sites / servers list + detail | `GET /api/v1/accounts/{id}/sites[/{site}]`, `/servers[/{server}]` |
| Site settings, connection, WordPress, infra | `/api/v1/accounts/{id}/sites/{site}/...` |
| Server restart, services, PHP/OPcache, firewall, users, SSH | `/api/v1/accounts/{id}/servers/{server}/...` |
| Create site | `POST /api/v1/accounts/{id}/sites` (`sites:write` + `sites.create`) |
| Site/server/database deletion | review `GET .../{resource}/deletion`, then `DELETE` with the returned confirmation |
| Offers / purchase requests | `/api/v1/accounts/{id}/billing/offers` and `/billing/purchase-requests` |
| Link a shared site | site connection + `POST .../sites/{site}/ssh-keys` (`sites.connection` + `sshKeys.install`) |

`create-server` has no shared equivalent (the panel only creates servers
through the purchase flow), so `plak panel create-server --account ID` fails
before any request. The legacy `providers` read is derived from the account's
offers catalog.

Shared delete commands perform the impact review first and send its
short-lived `confirmation` token; `--yes` only skips the local prompt, never
the review. Revoking the grant between review and confirmation yields `403`
or `409` and nothing is retried elsewhere.

### Linking shared sites

`plak panel link <panel-site> <local-site> --account ID` resolves the site,
reads its connection contract and authorizes the local public key through
`POST /api/v1/accounts/{id}/sites/{site}/ssh-keys`. The panel derives the
server and the site's linked system user internally, so linking needs
`sites.connection` + `sshKeys.install` + `ssh:authorize`, but not
`servers.view` or the numeric server id. The `.panel-link` file records
`account_id` (plus the existing panel URL, account identity, site/server ids
when exposed and type; never a token). `plak push`/`plak pull` revalidate the
same `/accounts/{id}/sites/{site}` path, so a revoked membership or a site
moved to another account stops the transfer.

## Linking (`plak panel link`, CLI-26)

`plak panel link <panel-site> <local-site> [--account ID]` authorizes one
local public key on the panel server (`ssh:authorize` scope), verifies SSH
access and the real site root (`StrictHostKeyChecking=accept-new`, wrong
paths never bind): `wp-config.php` marks a WordPress root and
`index.html`/`index.htm` a static web root. Both link the same way; push/pull
choose their flow from the local site. The command then creates/reuses an SSH
remote and records `.panel-link` (panel/account ids, `account_id` for shared
links, remote ids and the detected `type`, no tokens). `plak panel unlink` removes the
record only; installed SSH keys are removed in the panel (Servers > SSH
keys) and live independently of API keys.

A panel domain/remote holds one local site at a time: attaching a second
local site to the same remote warns, because their pushes overwrite each
other and the last one wins. In non-interactive runs, `link` reports every
missing flag (`--system-user`, `--path` when needed, and `--key` or
`--generate`) in one hint.

## Migrating (`plak push` / `plak pull`, CLI-27)

Linked sites revalidate the panel destination before anything destructive
runs: account/panel mismatch, a revoked shared membership, swapped remotes,
withdrawn or renamed sites and invalid tokens stop with an explanation
instead of migrating blindly. Shared links are checked through
`/api/v1/accounts/{account_id}/sites/{site}`; a `403`/`404` there never falls
back to the personal site. The transfer engine itself is unchanged
(CLI-7/CLI-6); manual remotes without `.panel-link` behave exactly as before.

## Writing — providers, servers, sites (CLI-40)

Opt-in scopes `servers:write` / `sites:write` (grant in panel Perfil >
API Keys; pairing keys carry read + SSH only — a `403` always tells you
how to grant them):

```bash
plak panel providers [--account ID] [--json]
plak panel offers [--account ID] [--provider NAME] [--family KEY] [--region ID|NAME] [--json]
plak panel buy-server --offer ID --region ID --name N [--account ID] [--os OS] [--database DB] [--php V] [--wait SECS] [--poll SECS] [--json] [--new]
plak panel purchase-request <id> [--account ID] [--wait SECS] [--poll SECS] [--json]
plak panel purchases [--account ID] [--json]
plak panel create-server --name N --provider ID --region ID --plan ID [--json]   # legacy, personal only
plak panel delete-server <id|name> [--account ID] [--yes] [--json]
plak panel restart-server <id|name> [--account ID] [--yes] [--json]
plak panel create-site --domain D --server <id|name> [--account ID] [--json]
plak panel delete-site <id|domain> [--account ID] [--yes] [--json]
```

Creation is async (`202 busy`): the CLI polls until `active`/`failed` (or
timeout, never a false success). Deletes confirm (or `--yes`); remote
removal is panel best-effort. `--json` never includes secrets.

`providers` is kept for older panels that still serve `/api/v1/providers`.
Current panels retire that endpoint, so the CLI derives the same
provider/region/plan references from `offers` instead of reporting a
misleading account error.

`create-server` is the legacy direct-creation path. Panels with per-server
billing answer `servers.purchase_required` (or retire the route); the CLI
guides to `offers`/`buy-server` and never falls back to global or comped
creation.

## Purchases — offers, approval and polling (CLI-50/51)

The panel sells new servers through an offer catalog. The catalog is readable
with `user:read`, so an account without a paid package can browse it. Buying
needs the opt-in `billing:request` scope (Perfil > API Keys); `buy-server`
does not require `user:read`, because the panel validates the offer/region
pair on the POST. A key with both scopes covers the full flow.

### Owner and member flow (`--account`)

In a shared account the **member requests and the owner approves/pays in the
panel**. The member needs `billing:request` plus the `requests.create` grant;
reading a request needs `requests.viewOwn`; the owner's approval/payment is
never delegated to the CLI. Requesting does not grant technical access to the
future server.

- `offers --account ID` reads the organization catalog and requires
  `requests.create` as well as `user:read`.
- `buy-server --account ID` posts to
  `/api/v1/accounts/{id}/billing/purchase-requests`. The response may contain
  **only the request id**; when the member also has `requests.viewOwn`, it
  includes a followable `detail_url` under `/api/v1/accounts/{id}/...`. The CLI
  stores the id and reports `pending_approval`; it never invents an approval
  URL for a member.
- Without `requests.viewOwn`, `--wait` cannot poll and the CLI returns the
  created id with an explanation. Re-running the same `buy-server` command
  resumes the local idempotency record instead of creating another request.
- `purchase-request <id> --account ID` uses the shared show route and fails
  with `403` when the member lacks `requests.viewOwn`; it does not fall back
  to the personal request.
- `purchases --account ID` filters the local records to that account.
- Members never receive `approval_url`, checkout, invoices, cards or the Polar
  customer portal from the CLI. In the personal flow `approval_url` remains
  the internal browser URL for the account holder.
- Idempotency is separated by account: the same offer/region/name/configuration
  can have an independent request in the personal workspace and in each
  shared account. Existing personal records keep their old fingerprint.

The device pairing grants `user:read` + `ssh:authorize` by default.
`plak connect --billing` asks the panel to grant `billing:request` when the
holder approves the device (PLA-277). Until the deployed panel grants it, the
CLI warns and the fallback is a manual API key with that scope:

```bash
plak connect --billing
plak connect status                    # shows scopes and purchase availability
printf '%s\n' "$PLAK_API_KEY" | plak connect --manual --token-stdin
```

`billing:request` can only request a purchase and read its status, never
approve or pay.

```bash
plak panel offers
plak panel offers --json
plak panel offers --provider AWS
plak panel offers --family arm
plak panel offers --region 13
plak panel buy-server --offer 12 --region 13 --name web-1
plak panel buy-server --offer 12 --region 13 --name web-1 --os ubuntu-26-04-lts --database postgresql --php 8.3
plak panel buy-server --offer 12 --region 13 --name web-1 --json
plak panel purchase-request 42 --wait 600 --poll 10
plak panel purchases --json
```

- `offers` returns one catalog entry per offer+region. Human output groups by
  `offer_id`, shows the Plak plan (`code`), family, provider plan, specs,
  reference price and every available region. `family`/`family_label` are
  optional: some providers (DigitalOcean, Vultr, UpCloud) omit them, and the
  CLI simply leaves the family out. `--provider`, `--family` and `--region`
  filter the catalog (region accepts an id or label).
- `buy-server` sends only `offer_id`, `provider_region_id`, `name`, the
  runtime configuration (`os_type`, `database_type`, `php_version`) and an
  idempotency key. It never sends a price or Polar product/price ID.
- Runtime defaults are `ubuntu-24-04-lts`, `mysql` and `8.4`. Allowed OS
  values are `ubuntu-22-04-lts`, `ubuntu-24-04-lts` and
  `ubuntu-26-04-lts`; databases are `mysql`, `mariadb` and `postgresql`;
  PHP is `5.6`-`8.5` (all values accepted by the panel). The panel normalizes
  `none` to `mysql`/`8.4` for web servers, and the CLI does the same before
  fingerprinting. The configuration is part of the local purchase
  fingerprint: changing `--os`, `--database` or `--php` with the same
  `--name` never silently resumes the previous request.
- In the personal flow the CLI prints only the panel's internal `approval_url`
  (for example `https://cloud.plak.io/billing/purchase-requests/42`). The
  account holder opens it in an authenticated browser and approves/pays there.
  In a shared flow the member gets only the request id (and `detail_url` when
  allowed); the owner approves/pays in the panel. The CLI never receives or
  prints the Polar checkout URL, customer portal URL or token.
- `--yes` is not financial approval. In non-interactive mode the command only
  requests the purchase and reports the approval URL or shared request id. A
  free account can request and explore; no VM is created until the holder
  approves and the backend confirms payment.
- The idempotency key is stored in
  `${PLAK_HOME:-$HOME/.plak}/panel-purchases.json` (dir `700`, file `600`)
  before the POST. Records are separated by panel, user, account and runtime
  configuration; personal and shared requests never collide. Re-running the
  same offer/region/name in the same account resumes the stored request; a
  lost response is retried with the same key, so a purchase is not duplicated.
  After a timeout re-run the same `buy-server` command (same key) or, if you
  have the request id, use `purchase-request <id>`; never a blind retry with a
  new key.
- Long polls tolerate transient failures (timeouts, refused connections,
  5xx): the CLI retries up to 3 consecutive times with backoff based on
  `--poll` and keeps the last known status. A timeout is reported differently
  from a refused connection. If polling stops for real, the request id and an
  explicit `purchase-request <id> --wait ...` resume command are always
  printed; stopping polling is never permission to create another purchase.
- Statuses: `pending_approval`, `approved`, `checkout_open`, `paid`,
  `provisioning`, `fulfilled` (success); `failed`, `cancelled`;
  `manual_review` and `provisioning_unknown` are ambiguous. Any status the CLI
  does not recognize is also treated as ambiguous (exit 3), never as success.
  Stop and check the panel/support; do not create another purchase.
- `expires_at` applies to `pending_approval`, `approved` and `checkout_open`.
  The CLI reports `expired` and asks for an explicit `--new`; it never silently
  creates a second request. `--new` is only accepted after `failed`/`cancelled`
  or an expired approval, never for `paid`, `provisioning`, ambiguous or
  unresolved requests.
- `purchases` lists the local request records (safe fields only). The token is
  never stored there or printed in `--json`.
- Deleting a paid server schedules cancellation for the end of the paid
  period; the CLI reports the panel message and does not claim immediate
  destruction. The subscription is cancelled in the Polar portal.

`--json` exposes `request_id`, `status`, `configuration` (`os_type`,
`database_type`, `php_version` when known), `approval_url`, `detail_url`,
`expires_at`, `created_at`, `resumed`, `approval_required`, and `account_id`
for shared requests, plus the flags `expired`, `timed_out`, `ambiguous` or
`interrupted` when applicable; a timed-out or interrupted poll also includes
`resume_command`. `approval_required` is true only while the holder still has
to act (`pending_approval`, `approved`, `checkout_open`); `expired` only
applies to those states, never to a terminal request. `approval_url` is null
in the shared flow; `detail_url` is only present when the panel allowed the
member to read requests. It never exposes a token, Polar URL, customer portal
URL or idempotency key.

Remaining API limitations (reported, not worked around with fragile
heuristics):

- A lost response has no lookup by idempotency key, so the CLI re-sends the
  same POST with the same key. The Panel returns the existing request; this is
  not a second purchase, but it is an HTTP retry.
- A `fulfilled` request does not include the created `server_id`; run
  `plak panel servers [--account ID]` to find the new server.
- The shared purchase POST may return only `{id}`. It does not include status,
  configuration or expiry; `detail_url` is present only with
  `requests.viewOwn`. Without that permission the CLI cannot poll and reports
  the id as pending instead of probing another route.
- The shared server list/detail is intentionally minimal: no IP, provider,
  site list or `wp_cli_installed`. The CLI uses the operation responses (for
  example WP-CLI install) rather than inventing fields or retrying personal
  detail.
- There is no shared `POST /api/v1/accounts/{id}/servers` (legacy direct
  create) or shared `providers` endpoint. Use `offers`/`buy-server`; the CLI
  derives provider/region references from the account offers catalog.

## WordPress (`plak panel wp-*`, CLI-41)

All WordPress commands accept `--account ID` and keep that account while
resolving the site and polling async settings. Reads (`user:read`):
`wp-overview`, `wp-themes`, `wp-plugins` (with `--refresh`). Mutations
(`sites:write`): `wp-complete-install`,
`wp-mark-installed`, `wp-install-wpcli`, `wp-xmlrpc --block|--allow`,
theme/plugin `activate|deactivate|update|install|delete`, `wp-search-replace`
(`--dry-run` or confirm), guarded `wp-cli -- <command>`, async
`wp-set-php --version` (polled) and `wp-set-robots`. Partial results
(`updated/failed`) are always shown; destructive remote wp-cli is denied
server-side.

`wp-complete-install` accepts `--password-stdin` (preferred: the secret does
not enter argv or shell history) and the legacy `--password P`. With
`--json`, `wp-set-php` prints one final object after polling
(`{"php_version":"8.3"}`) or `{"php_version":"...","timed_out":true}`; it does
not emit the intermediate 202 response.

## Site infra (`plak panel db-*|cron-*|cert-*|redirect-*|alias-*|dns-*|authuser-*|cache-*|app-*`, CLI-43)

Databases, cronjobs, certificates, redirects, aliases, DNS (Cloudflare),
HTTP auth, cache (FastCGI/OPcache) and one-click apps on personal or shared
sites (`--account ID`). Reads need `user:read`; mutations need `sites:write`
(+ package update policy) and the matching organization grant. Local resources
are addressed by panel id; remote-only ones (DNS records, HTTP auth users) by
their remote id. Deletes confirm or `--yes`; a shared database delete first
calls its `.../deletion` review and sends the returned confirmation. Creation
is synchronous where the panel is (databases) or async where it is not (apps,
polled via `app-info`).

## Server operations (`plak panel *`, CLI-42)

Services (`service-list`, `service-restart`, `service-reload`), WP-CLI
(`wpcli-install` polled, `wpcli-uninstall`), PHP (`php-info`, `php-install`,
`php-cli-set`), OPcache (`opcache-enable|disable|refresh`), firewall
(`firewall-list|add|del`) and system users (`users-list`, `users-add` shows
the password once, `users-del`). All accept `--account ID`; the server is
resolved and every status/operation stays in that account. Reads need
`user:read`; mutations need `servers:write` (+ package update where the panel
requires it) and the organization grant. Everything is synchronous
server-side: a 200 only comes back when Ploi answered. Shared WP-CLI install
uses the operation response because the minimal shared server detail does not
expose `wp_cli_installed`.

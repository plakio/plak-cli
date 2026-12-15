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
plak panel domains connect|connections|authorization|zones|list|show|add [...] [--account ID] [--json]
plak panel domains dns list|add|update|del <domain> [...] [--account ID] [--json]
plak panel domains tls <domain> [--json]
plak panel domains tls-update <domain> [--mode M] [--min-tls V] [--tls13 on|off] [--yes] [--json]
plak panel site-https|site-https-issue|site-https-operation <site> [...] [--account ID] [--json]
plak panel domains registrar search|check|quote --connection ID [...] [--json]
plak panel domains requests|request|request-create|request-withdraw [...] [--account ID] [--json]
plak panel dns-publication|dns-publication-retry|dns-publication-confirm|dns-publication-remove-previous <site> [--account ID] [--json]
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

## Domains — provider connections, zones and inventory (CLI-60)

`plak panel domains ...` connects an external provider account
(Cloudflare) to a Plak account through the browser, lists the connected
accounts and their zones, and claims domains into the account. The panel
owns every provider token: the CLI never asks for a provider API key or
OAuth token, it only starts the authorization, prints its human URL and
expiry, polls its state and consumes the inventory.

```bash
plak panel domains connect [--capability CAP]... [--no-open] [--wait SECS] [--poll SECS] [--json]
plak panel domains connections [--json]
plak panel domains authorization <id> [--wait SECS] [--poll SECS] [--json]
plak panel domains zones --connection ID [--json]
plak panel domains list [--connection ID] [--page N] [--per-page N] [--all] [--json]
plak panel domains show <id|domain> [--json]
plak panel domains add --connection ID (--zone ZONE_ID | --name DOMAIN) [--json]
plak panel domains dns list <domain> [--type T] [--name N] [--content C] [--page N] [--per-page N] [--all] [--json]
plak panel domains dns add <domain> --type T [fields] [--json]
plak panel domains dns update <domain> <record-id> [fields] [--expected-json JSON|--expected-file FILE] [--json]
plak panel domains dns del <domain> <record-id> [--yes] [--expected-json JSON|--expected-file FILE] [--json]
plak connect --domains   # pair requesting all five Dominios V1 scopes
```

- Domain routes only exist under `/api/v1/accounts/{id}`. With
  `--account ID` that account is used verbatim; without it, the personal
  organization (the `personal:true` entry of `plak panel accounts`) is
  resolved. A token without `user:read` cannot auto-resolve and must
  pass `--account ID` explicitly. Nothing ever falls back to another
  account: `403`/`404` stops the command in the selected account.
- `connect`/`connections`/`authorization`/`zones`/`add` are owner-only
  and need the `domains:manage` token scope. `list`/`show` need
  `domains:read` plus the `domains.view` grant: the owner sees every
  claimed domain, a member sees only delegated domains (connection name
  hidden, id shown) and needs no sites at all. `plak connect --domains`
  requests all five Dominios V1 token scopes together (`domains:manage`,
  `domains:read`, `domains:dns-write`, `domains:tls-write`,
  `domains:requests`); on approval the panel shows an optional **Domain
  access** checkbox with the requested scopes and grants exactly those.
  The same five appear in **Perfil > API Keys** (Domains group) for
  manual keys. `plak connect status` reports `domains_granted` as `true`
  (all five), `"partial"` (some, listing the missing ones in human
  output), `false` (none) or `null` (panel reported no scopes).
- `--connection ID` is always the numeric domain-connection id from
  `domains connections`. Provider aliases are never matched by name:
  two similar aliases cannot be confused because a non-numeric
  `--connection` is refused before any request.
- `connect` accepts repeatable `--capability` values (`dns.read`,
  `dns.write`, `tls.read`, `tls.write`, `registrar.read`,
  `registrar.write`); without them the panel default applies
  (`dns.read`, `dns.write`, `tls.read`, `tls.write`). It prints the
  authorization URL, opens it unless `--no-open`, shows the expiry
  (10 minutes) and polls (`--wait`, default 600s; `--poll` default 10).
  A timeout exits `3` with a `resume_command`
  (`plak panel domains authorization <id> --account <id>`); `failed` /
  `expired` are reported as such, never as success. Unknown statuses are
  ambiguous (exit `3`), never success.
- `zones` shows each provider zone with its zone id, status and claim
  state (`domain #<id>` in this account, "claimed elsewhere", or `-`).
- `list` is the delegated inventory: paginated like sites/servers
  (`page`/`per_page`, `--all` walks every page), optionally
  filtered by `--connection`. Statuses include `pending_delegation`.
  `show` accepts a numeric id or one exact domain name; an ambiguous
  name (the same zone name claimed via two connections) lists the
  candidate ids and asks for the numeric id.
- `add` claims explicitly: by `--zone ZONE_ID` from `zones`, or by exact
  `--name DOMAIN` inside the selected connection. A zone managed by
  another account answers `409 domain.already_managed` and nothing is
  retried elsewhere.
### Zone DNS records (CLI-61)

`plak panel domains dns ...` manages the records of one claimed zone
through the panel. `<domain>` is the numeric domain id or the exact
domain name in the selected account; records are addressed by their
provider record id from `dns list`.

```bash
plak panel domains dns list alpha.example --all
plak panel domains dns list 301 --type MX
plak panel domains dns add alpha.example --type A --name tienda --content 203.0.113.24 --ttl 300
plak panel domains dns add alpha.example --type MX --name @ --content mail.alpha.example --priority 20
plak panel domains dns add alpha.example --type SRV --name _sip._tcp --weight 5 --port 5060 --target sip.alpha.example
plak panel domains dns add alpha.example --type CAA --name @ --data '{"flags":0,"tag":"issue","value":"letsencrypt.org"}'
plak panel domains dns update alpha.example rec-a --content 203.0.113.25 --expected-file record.json
plak panel domains dns del alpha.example rec-a --yes
```

- Supported types: `A`, `AAAA`, `CNAME`, `MX`, `TXT`, `SRV`, `CAA`.
  `--name` is relative to the zone (`@` = zone apex, default), `--ttl`
  is `1` (automatic) or `60..86400`, `--proxy` only applies to
  A/AAAA/CNAME and forces automatic TTL, `--priority` is MX/SRV, and
  SRV also accepts structured `--weight/--port/--target` (or `--data`
  JSON for SRV/CAA). `update` sends only the fields given. Client-side
  validation (type, TTL, numeric fields, proxy rules) runs before any
  request; field errors from the panel (`422`) are printed per field.
- Reading needs `domains:read` + `dns.view`. Writes need the
  `domains:dns-write` token scope plus the matching
  `dns.create`/`dns.update`/`dns.delete` grant and the `dns.write`
  provider capability on the connection. A member without the grant
  manages nothing (the panel answers 404/403 in that account; the CLI
  never falls back to another account).
- `list` is paginated by the panel (`meta.page/per_page/total_count/
  total_pages` in `--json`; `--all` walks every page). Records the
  provider manages, or of unsupported types (e.g. DS/NS), are shown
  read-only with their reason and are refused by `update`/`del`
  *before* any write is attempted. Deletes confirm (or `--yes`).
- Concurrent edits: pass `--expected-json` or `--expected-file` with a
  record snapshot from `dns list --json`. If the record changed since
  you read it, the panel rejects the write with `409`
  `domain.dns_record_conflict` and the CLI shows the current record;
  re-read and retry with a fresh snapshot. The CLI never auto-retries
  a conflicted write.
- Uncertain writes: a timeout after sending, or `502
  domain.dns_write_uncertain`/`domain.provider_unavailable`, or a
  provider `429` are reported as unconfirmed. Re-read the zone with
  `dns list` before retrying — the record may already exist. The panel
  itself re-reads after provider failures and only answers uncertain
  when it cannot find/verify the write; it never presents an
  unconfirmed write as saved, and neither does the CLI.
- These are the *zone* records a domain owner controls. They are a
  different surface from the legacy site-infra `plak panel dns-list|
  dns-add|dns-update|dns-del <site>` commands (CLI-43), which keep
  working unchanged on personal/shared sites.

### Site DNS publication (CLI-61)

When a site is created, renamed, or deleted, the panel tracks and
writes the DNS record for the site hostname itself (only when a claimed
zone in the same account covers it). `create-site`, `rename-site`, and
`delete-site` surface that state as `dns_publication` (human output and
`--json`) with the next action to resume it. The CLI never repeats a
`create-site` POST to drive DNS and never writes zone records for a
site by itself; retries reassociate the existing site operation.

```bash
plak panel dns-publication <site> [--account ID] [--wait SECS] [--poll SECS] [--json]
plak panel dns-publication-retry <site> [--account ID] [--wait SECS] [--poll SECS] [--json]
plak panel dns-publication-confirm <site> [--account ID] [--yes] [--json]
plak panel dns-publication-remove-previous <site> [--account ID] [--yes] [--json]
plak panel rename-site <site> --domain NEW [--account ID] [--wait SECS] [--poll SECS] [--json]
```

- Statuses: `published`, `pending`/`publishing` (follow with
  `dns-publication --wait`; a timeout exits `3` with a
  `resume_command` and never re-creates the site),
  `pending_provider` (provider confirmation pending; retry reassociates
  the existing operation), `conflict` (the destination name is occupied
  by another record — compare current vs desired, then confirm the
  replacement explicitly with `--yes`; the CLI sends the current record
  as the expected snapshot so a record changed in between conflicts
  instead of being silently replaced), and `manual` (needs a human fix
  first: no linked zone, expired authorization, missing `dns.write`
  capability, no edge coverage, or missing `domains.publish` grant;
  `retryable` ones name the retry command).
- Scopes: publication writes need the `sites:write` token scope;
  publishing/replacing also needs the `domains.publish` grant and a
  `dns.write`-capable connection, all enforced by the panel.
- `rename-site` is shared-account only (`--account ID` required):
  personal site rename has no panel API route, and the CLI refuses
  before sending anything. A rename publishes the new hostname and
  keeps the previous record; remove it afterwards with
  `dns-publication-remove-previous --yes` when the panel offers it.
- `delete-site` shows the publication state from the deletion review
  (shared accounts) and includes `dns_publication` in `--json`. The
  panel removes the Plak-created record for the deleted site when it is
  unchanged; reused/pre-existing records are kept.

### Zone TLS settings (CLI-62)

`plak panel domains tls` shows the zone's visitor (edge) and origin
TLS settings exactly as the panel reports them, including what the
plan actually offers; `tls-update` changes them. Coverage is never
deduced locally: each hostname in the zone carries the panel's
diagnosis.

```bash
plak panel domains tls alpha.example
plak panel domains tls 301 --json
plak panel domains tls-update alpha.example --mode strict --yes
plak panel domains tls-update alpha.example --min-tls 1.2 --tls13 on --yes
```

- Visitor settings: minimum TLS version (`1.0`–`1.3`) and TLS 1.3
  on/off. Origin mode: `off`, `flexible`, `full`, or `strict`.
  The show output lists, per hostname in the zone, whether HTTPS is
  `covered` by the edge certificate, served `dns_only` by the origin
  certificate, `not_covered` (proxied but no edge coverage),
  `pending` (edge certificate still validating), or has `no_record`,
  plus the universal-SSL status and the affected-sites scope. Zone
  changes affect every hostname in the zone, including ones outside
  Plak (`other_hosts_possible`).
- Reading needs `domains:read` + `tls.view`. Writes need the
  `domains:tls-write` token scope, a separate grant per area
  (`tls.edge` for visitor settings, `tls.origin` for the origin mode),
  and the `tls.write` provider capability. `tls-update` preflights
  from the panel-reported `can_edit` flags and plan capabilities:
  not-editable areas and plan-unavailable values (e.g. minimum TLS 1.3
  or TLS 1.3 on a plan without it) are refused before any write, with
  the supported values listed. The change summary (current → desired,
  affected sites) is confirmed before patching (`--yes` in
  non-interactive runs); already-matching values write nothing.
  Only changed fields are sent. If the panel cannot confirm the write
  (`domain.tls_write_uncertain`, timeout after sending), the CLI shows
  the current settings from the error/response and asks you to re-read
  with `domains tls` before retrying. Expired provider authorization
  and missing `tls.write` capability are reported with the reconnect
  command to fix them.

### Site HTTPS / origin certificates (CLI-62)

`plak panel site-https` diagnoses both legs of HTTPS for a site from
the panel's own state: the DNS publication (record, proxying, and the
panel-reported edge coverage) and the installed origin certificate
(status, expiry, wildcard), plus the latest issuance operation. It
never sends key material (the panel never returns any) and never
creates the ACME DNS-01 challenge TXT record itself — the panel owns
issuance, installation, activation, verification, and renewal.

```bash
plak panel site-https tienda.example
plak panel site-https tienda.example --wait 300 --poll 15
plak panel site-https-issue tienda.example [--renew] [--wildcard] [--wait SECS] [--poll SECS]
plak panel site-https-operation tienda.example <operation-id> --wait 600
```

- Scopes: reads need `user:read` (personal) or the account
  `certificates.view` grant; starting an operation needs `sites:write`
  plus `certificates.create` (and `domains.publish` placement;
  wildcards need unrestricted publish). The panel enforces all of it;
  the CLI preflights from the panel-reported `can_issue` and
  `needs_reconnect` flags and starts nothing when they refuse.
- `site-https-issue` starts (or renews) through
  `POST …/sites/{id}/https/operations` and follows the single
  operation it returns (queue → issuing → installing → verifying →
  active), by `GET` polling only. If an operation is already running,
  it follows that one instead of starting a duplicate. A poll timeout
  exits `3` with a `resume_command`
  (`site-https-operation <site> <id> --wait …`); a failed operation
  exits `1`. Re-running `site-https-issue` never duplicates an active
  operation. `--json` emits one stable object (`site_id`, `https`
  with the panel presenter payload verbatim, `account_id` when
  scoped, plus `timed_out`/`unknown_status` and `resume_command`
  when applicable) with no secrets.
- Interpretation shown by the diagnosis: DNS-only hostnames are
  served by the origin certificate (zone edge settings do not apply);
  proxied hostnames need edge coverage, which only the panel reports.
- Renewal and reconnect: origin certificates renew automatically
  before expiry (the panel queues `renew` operations). If issuance or
  renewal hits `reconnect_required` (expired/revoked provider
  authorization), the diagnosis says so explicitly: reconnect with
  `plak panel domains connect` — granting `dns.write` so the DNS-01
  challenge can be placed — then re-run `site-https-issue --renew`.
  Failed operations name their `error_code` (ACME issuance, install,
  activation, verification, authorization) with the matching next
  step. Legacy `cert-list|cert-add|cert-del` (CLI-43, Ploi-managed
  certificates) are a different surface and keep working unchanged.

### Registrar: search, quote and domain requests (CLI-63)

```bash
plak panel domains registrar search --connection 501 --q estudio
plak panel domains registrar check --connection 501 --name taken.dev --name nuevo.com
plak panel domains registrar quote --connection 501 --domain nuevo.com --period 2
plak panel domains request-create --connection 501 --domain nuevo.com --period 2 [--auto-renew] [--wait SECS]
plak panel domains requests [--status pending_approval] [--connection 501]
plak panel domains request <uuid> [--wait SECS] [--poll SECS]
plak panel domains request-withdraw <uuid> --yes
```

- Search/check/quote are read-only and never register anything. They
  always name the payer connection explicitly (`--connection` is
  required and never guessed, even with one eligible connection),
  because pricing and currency are per connection. Quote answers
  carry first-year, renewal, and total cents plus the currency and
  an `expires_at`; taken names, premium domains, and unsupported
  extensions are refused with the panel's stable codes. Creating a
  request re-checks availability and pricing authoritatively; the CLI
  never sends a price.

- `request-create` never charges. It stores one idempotent request
  (`pending_approval`) in `${PLAK_HOME:-$HOME/.plak}/panel-domain-requests.json`
  (directory `700`, file `600`, no secrets) keyed before the POST by
  panel, user, account, connection, domain, period, and auto-renew.
  Re-running the same command resumes that request — same
  idempotency key, no second POST while it is non-terminal; after a
  terminal state it refuses and asks for `--new`. After a lost response
  (timeout/transport failure) it reports the outcome as uncertain and
  re-running the same command returns the same request (the panel
  replays by key, or conflicts if the same key was reused with
  different terms). A second active request for the same
  name+connection is refused by the panel; the same name on another
  connection is a different request. Server purchases
  (`buy-server`, separate records under billing) are a different
  surface and are never mixed with domain requests.

- Statuses are reported distinctly: `pending_approval` (awaiting the
  owner's browser review; no charge), `approved` (owner approved,
  with the approved prices — a change versus the quoted total is
  flagged as `price_changed`), `registering`, `registered` (terminal),
  `rejected` and `withdrawn` (terminal; the name is free again),
  `failed` (terminal, with the owner's `last_error_code`), and
  `manual_review` (ambiguous: stop and check the panel; polling exits
  `3` with a resume command). `--wait` polls only with GETs and also
  exits `3` on timeout with a `resume_command` that stays in the same
  account. Unknown statuses are never treated as success.

- `--json` for create/show/withdraw is one stable object:
  `request_id`, `status`, `domain_name`, `connection_id`,
  `connection_name`, `period_years`, `auto_renew`, `currency`,
  `quoted` (and `approved` when the panel reports it),
  `price_changed` when applicable, `account_id`, `resumed` on
  replay/resume, and `timed_out`/`manual_review`/`unknown_status`
  plus `resume_command` when polling stops early. `detail_url` is
  emitted only for the full owner presenter (the internal panel
  review page to open in an authenticated browser); a member receipt
  has `detail_url: null` and no owner-only fields
  (`external_account_id`, approver data, provider registration ids are
  never printed by the CLI). There is no approval from the CLI:
  `request-withdraw --yes` only withdraws a pending request, and no
  command ever sends the Bearer token to the web review URL, asks for
  provider keys, or executes a charge.

- Scopes: search/check/quote need `domains:read`, the
  `domainRequests.create` grant, and the `registrar.read` capability
  on the selected connection (a live authorization; missing
  capability/expired authorization are reported with the reconnect
  command). Creating needs `domains:requests`; listing/showing needs
  `domains:read` — members see only their own requests (receipt
  shape). Withdrawal needs `domains:requests` plus
  `domainRequests.withdrawOwn` for members. Revoked grants answer
  `403`/`404` in the selected account; nothing is retried against
  another account or connection.

- `--json` for `connect`/`authorization` is one stable object
  (`authorization_id`, `status`, `authorize_url`, `expires_at`,
  `connection_count`, `connection_ids`, `account_id` when scoped, plus
  `timed_out`/`interrupted`/`unknown_status` and `resume_command` when
  applicable). `list`/`connections`/`zones`/`show`/`add` pass the panel
  envelope through. No output ever includes a provider token.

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

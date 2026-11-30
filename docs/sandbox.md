# `plak sandbox` — disposable sites

`plak sandbox` creates disposable WordPress sites through
`sandbox.plak.io`. A 24-hour sandbox needs no account. When this machine is
connected to the panel (`plak connect`), creation goes through the panel API,
the sandbox appears in the panel, and extended durations are available.

Set `PLAK_SANDBOX_URL` for staging or tests (default
`https://sandbox.plak.io`).

## Model

- A sandbox is independent of local sites and of panel servers: it lives at
  `https://<subdomain>.plak.cloud`.
- The site UUID is an access link: `/s/<uuid>` shows the site details and
  credentials. Share that link only with people who need admin access.
- To share only the site preview, share the site URL
  (`https://<subdomain>.plak.cloud`), not the `/s/<uuid>` page.
- The CLI stores only metadata in
  `${PLAK_HOME:-$HOME/.plak}/sandbox-sites.json` (mode `600`): UUID, subdomain,
  domain, URLs, status, plugins, duration, expiration, origin, panel ids and
  sync timestamps. It never stores WordPress or database passwords.
- There is no `delete`: sandboxes expire automatically and the admin cleans
  them up. `plak sandbox` never deletes or extends a sandbox.
- Sandboxes created through the panel are owned by the account. The UUID is
  still the capability link; the panel API never returns credentials.

## Commands

```bash
plak sandbox create demo
plak sandbox create demo --email me@example.com --plugin devkit
plak sandbox create demo --duration 7d          # connected panel only
plak sandbox create demo --offline              # force the public 24h flow
plak sandbox list
plak sandbox list --local                       # skip the panel
plak sandbox show demo
plak sandbox show demo --secrets
plak sandbox show demo --refresh                # refresh from the panel
plak sandbox open demo
plak sandbox open demo --info
plak sandbox import https://sandbox.plak.io/s/<uuid>
plak sandbox import https://sandbox.plak.io/s/<uuid> --sync
plak sandbox sync [--dry-run]
plak sandbox link demo mysite
plak push mysite
plak pull mysite
plak sandbox unlink mysite
plak sandbox links
```

### Creation

- Without a connection (or with `--offline`), `create` uses the public
  `POST /api/v1/public/sites` endpoint. It is limited to 24 hours and is
  rate-limited by IP.
- With a connection, `create` first reads
  `GET /api/v1/sandboxes/options`: the panel decides which durations and
  plugins the account may use. The CLI validates the request against that list
  and does not hardcode it.
- `--duration` accepts hours (`24h`, `168h`) and days (`3d`, `7d`, `14d`,
  `30d`). Without the flag the duration is 24h.
- Connected creation is asynchronous: `POST /api/v1/sandboxes` returns `202`
  and the CLI polls `GET /api/v1/sandboxes/{id}` every `--poll` seconds (default
  5, to stay under the panel's per-sandbox throttle) until `active`/`failed` or
  `--timeout` (default 180s). A `429` during polling is honored with a backoff.
- Both flows send an `Idempotency-Key`. A timeout keeps the pending key
  locally; re-running the same command reuses it so a retry does not create a
  second sandbox. Changing email, plugins, duration or panel generates a new
  key and replaces the pending record.
- Creation prints the site URL, `/s/<uuid>` info page, credentials when the
  public API is reachable, duration and expiration. `--json` prints the API
  response; connected creation adds `site`, `meta` and `credentials` when
  available, and never includes passwords in local state.

### Listing

- Offline, `list` reads only the local file.
- Connected, `list` merges local records with the panel list. Panel-only rows
  are shown with `source=panel` and are not cached locally. Local rows are
  `source=cli`; `pending_sync` marks records not yet linked to the panel.
- `--local` skips the panel and never prints panel-only rows.
- If the panel is unreachable, `list` prints a warning and keeps showing local
  rows with exit code 0. `--json` remains parseable.

### Show and open

- `show` resolves a local subdomain/UUID first, then the panel. It refreshes
  status and expiry from the public API; `--refresh` asks the panel to sync the
  row first.
- Credentials are hidden unless `--secrets` is passed, and only for active
  sandboxes. They are fetched from the public API and never persisted.
- `open` opens the site URL; `--info` opens the `/s/<uuid>` page. Both resolve
  local or panel sandboxes.

### Link and pull

`plak sandbox link <sandbox> <local-site>` binds a local WordPress site to a
sandbox as its active target. It writes `.sandbox-link` (mode `600`) and points
`.remote` at the internal alias `sandbox-<subdomain>`; no SSH host or key is
created. The public sandbox endpoint is revalidated before the link is written.

`plak pull <local-site>` detects the active sandbox link and downloads the
export over HTTPS (`POST /transfers` + signed download), validates the ZIP and
SQL dump, and restores locally with the same Plak engine used by SSH pulls.
The destination confirmation is unchanged; use `--yes` for automation.
`--proxy-uploads` and `--dry-run` are SSH/static-only and are rejected for a
sandbox pull.

`plak sandbox unlink <local-site>` removes the link and, only when `.remote`
still points at the sandbox, removes that active target. A production SSH
remote is never removed. `plak sandbox links` lists active and dormant links.

A local site has one active target at a time. `plak remote attach production
mysite` keeps the sandbox link dormant; `plak sandbox link` re-activates it.
`plak push mysite` uploads the local backup over HTTPS and restores it in the
sandbox; `plak pull mysite` does the reverse. Both keep the destructive
confirmation and accept `--yes` for automation.

### Import and sync

- `import` extracts the UUID from a `/s/<uuid>` URL, validates it against the
  public API and adds it to the local list with `origin=import`.
- `sync` requires a connected panel with `sandboxes:write`. It uploads local
  records with `synced_at=null` through `POST /api/v1/sandboxes/import`, using
  the UUID. Re-running sync is idempotent.
- A `404` marks the local record expired; a `409` (UUID linked to another
  account) leaves it local and reports the conflict; network/5xx failures keep
  it pending for a later retry. Records linked to another panel URL or panel
  user are skipped instead of mixing accounts.
- `--dry-run` lists what would be uploaded without writing. `--json` returns
  `{"data": [...], "dry_run": bool}`.
- `import --sync` links the sandbox in the same step.

## Scopes and connection

Panel writes need `sandboxes:read` and `sandboxes:write`. Current pairing grants
them by default. If a manual API key was created without them, create a key with
those scopes in **Perfil > API Keys** or reconnect with `plak connect`. A
missing scope produces an actionable error; `create --offline` still works for
24h sandboxes.

## State schema

`~/.plak/sandbox-sites.json` is schema `version: 2`:

- `sites.<uuid>`: `uuid`, `subdomain`, `domain`, `url`, `public_url`, `status`,
  `plugins`, `duration_hours`, `expires_at`, `created_at`, `updated_at`,
  `origin` (`cli`/`import`), `via` (`direct`/`panel`), `sandbox_url`,
  `panel_url`, `panel_user_id`, `panel_id`, `synced_at`.
- `pending.<subdomain>`: `idempotency_key`, `payload_hash`, `email`, `plugins`,
  `duration_hours`, `mode` (`direct`/`panel`), `panel_url`, `panel_user_id`,
  `created_at`.

Version 1 files are migrated atomically on first use. Writes are atomic
(`tempfile` + `os.replace`), the directory is `700` and the file `600`.

## Rate limits and errors

Public creation is rate-limited by IP (the exact quota is configured by
Sandbox). `429` prints `Retry-After`; `503` means creation is temporarily
disabled; `422` usually means invalid input or a taken subdomain. Panel `422`
responses can include the allowed durations/plugins; the CLI prints them.
The CLI never prints a token and never sends WordPress or database passwords
anywhere.

# plak

Plak CLI is a Bash + [gum](https://github.com/charmbracelet/gum) tool for everyday local developer tasks:

- SSH server aliases in `~/.ssh/config`
- Local domain entries in `/etc/hosts`
- SSH keys in `~/.ssh`
- Local WordPress and static HTML sites served through Caddy/FrankenPHP
- Local dashboard, editor and Adminer in English, Spanish, Portuguese and French ([docs](docs/i18n.md))

It follows a modular structure: source files are compiled into a single distributable `plak.sh` script.

## Quickstart

```bash
# Install Plak CLI
curl -fsSL https://plak.sh/install | bash

# Install local dependencies
plak install

# Create a WordPress site
plak add my-site

# Access the dashboard
open https://plak.localhost
```

## Requirements

- Bash 3.2 or newer (the macOS system Bash works)
- Homebrew on macOS (used by `plak install` for `gum`, MariaDB and Mailpit)
- `gum`
- `ssh` and `ssh-keygen`
- `frankenphp`, `mariadb`, `mailpit`, and `wp-cli` for local site management
- `sudo` for writing to `/etc/hosts` when needed

The universal installer installs the CLI and then offers to install the local
stack with `plak install`. On macOS that step needs Homebrew and the Xcode
Command Line Tools it requires; the installer can set both up for you. If the
stack cannot be set up, it offers to install just the CLI. For agents, CI and
scripted machines the whole flow can run without prompts; see below.

## Installation

Install Plak with Homebrew:

```bash
brew install plakio/tap/plak-cli
```

Or tap the repository first:

```bash
brew tap plakio/tap
brew install plak-cli
```

Update a Homebrew install with `plak update`: it repairs the keg link if
needed, runs `brew upgrade plak-cli`, refreshes the global agent skill and
then refreshes the local UI. For a direct `brew install`/`brew upgrade`, run
`plak skill install` afterwards (the formula caveat says so). You can
also update manually with `brew upgrade plak-cli` followed by `plak reload`.
If an older standalone upgrade replaced the Homebrew symlink with a regular
file, `plak update` repairs it automatically; `brew link --overwrite plak-cli`
does the same repair on its own.

You can also install Plak directly with the installer script:

```bash
curl -fsSL https://plak.sh/install | bash
```

By default the installer asks before installing Homebrew and the local stack.
On macOS it resolves Homebrew first, places the CLI in Homebrew's bin
directory, and then offers to run `plak install`. For agents, CI and other
non-interactive machines:

```bash
# CLI + local stack, no prompts
curl -fsSL https://plak.sh/install | PLAK_YES=1 bash

# CLI only
curl -fsSL https://plak.sh/install | PLAK_CLI_ONLY=1 bash
```

`PLAK_YES=1` installs Homebrew on macOS when it is needed for MariaDB, Mailpit
or gum. The process may still ask for a sudo password; run it in a terminal or
configure passwordless sudo for the agent. On a fresh Mac, install the Xcode
Command Line Tools first with `xcode-select --install`, because Apple's GUI
installer cannot finish non-interactively. On Windows, use the bootstrapper:

```powershell
irm https://plak.sh/install.ps1 | iex
```

It installs **Ubuntu 24.04 LTS inside WSL2** with systemd. Docker is not
required. If the bootstrapper is unavailable, follow the manual flow and
troubleshooting in [docs/windows.md](docs/windows.md).

Agent prompt:

```text
Install Plak CLI and its local stack with:
curl -fsSL https://plak.sh/install | PLAK_YES=1 bash
If sudo asks for a password, ask me to type it and do not store it.
```

For a full setup that also creates a local WordPress site, the stable prompt
is:

```text
Set up a new WordPress site locally with Plak. Fetch and follow:
https://plak.sh/agent-setup/prompt.md
```

That URL serves [agent-setup/cli/prompt.md](agent-setup/cli/prompt.md), which contains
the exact install, verification, site-creation and safety steps for an agent.
It can be served from `plak.sh` with a redirect to the raw file on `main`,
like the existing `/install` redirect.

The Plak.io/panel onboarding prompt lives at
`https://plak.io/agent-setup/prompt.md` and maps to
[agent-setup/panel/prompt.md](agent-setup/panel/prompt.md). It is the unified
onboarding guide: it detects whether the user starts from the panel (already
signed in) or from plak.io (no session), signs in or creates the account by
email when needed, lets the user choose CLI, MCP or both, and verifies the
connection and account. It also includes the manual connector steps for
ChatGPT web and Claude web.

The installer and `plak update` use the newest stable `vX.Y.Z` Git tag. They validate the downloaded script against that tag's embedded version and never install unreleased commits from `main`. If the tag cannot be resolved or validated, the existing installation is left untouched. On macOS arm64 the installer uses `/opt/homebrew/bin` only when that directory is already on `PATH`; otherwise it installs to `/usr/local/bin`. If the destination is not on `PATH`, it prints the line to add. See [docs/homebrew.md](docs/homebrew.md#stable-channel-selection-rules) for selection and failure behavior. The universal installer and `plak update` also install/refresh the global Plak agent skill at `~/.agents/skills/plak-cli` (set `PLAK_INSTALL_SKILL=0` to opt out). `plak update` also refreshes the local dashboard, HTML editor and Adminer theme, so the new UI appears without a separate `plak reload`. On Homebrew, `plak update` delegates the CLI update to `brew upgrade plak-cli`, refreshes the global skill and then reloads the UI; `brew upgrade plak-cli` followed by `plak reload` remains the manual path.

Install or refresh the global Plak agent skill:

```bash
plak skill install
```

The universal installer and `plak update` refresh it automatically; run
`plak skill install` manually after a direct Homebrew install/upgrade or to
also refresh the wp-mcp companion. Use `--no-companion` to install only the
Plak skill.

In WSL, `plak skill install` installs in both the WSL home and the Windows
user profile, so agents running natively on Windows can discover the skill.
Use `--no-windows` (or `PLAK_SKILL_NO_WINDOWS=1`) to keep the install local.
If Windows is not reachable, Plak installs locally and says so.

The Windows copy includes a short note explaining how to invoke Plak through
`wsl.exe -d <distribution> -- bash -lc 'plak ...'`. See
[agent skills from WSL](docs/skills-wsl.md) for destinations,
`PLAK_WINDOWS_HOME`, and limitations.

For local development, Plak can also install/check the local site stack:

```bash
./plak.sh install
```

### PHP runtime security

Sites are served by PHP embedded in FrankenPHP, not by the host `php` and not
by the Bash CLI. `plak install` and `plak update` probe that embedded PHP and
verify it before replacing the runtime; `plak health php` reports the effective
CLI and web versions and whether they include the fixes for
CVE-2026-109618/CVE-2026-109619 (PHP 8.5.12, 8.4.27, 8.3.36 or 8.2.35):

```bash
plak health php
plak health php --json
```

Updating `plak-cli` with Homebrew or patching the host PHP does not patch the
runtime that serves sites. `plak update` updates the owning channel, validates
the artifact, replaces it atomically and restarts the service; a Caddy reload
alone keeps the old PHP process. On macOS, a standalone static binary in the
Homebrew prefix is not mistaken for a `frankenphp` formula: Plak only uses
`brew upgrade` when the selected path is actually owned by an installed
formula. See [docs/php-security.md](docs/php-security.md) for the advisory,
component matrix, verification commands and migration steps.

## Development

Compile the distributable script:

```bash
./compile.sh
```

Run locally:

```bash
./plak.sh status
./plak.sh server list
```

Run smoke tests:

```bash
./tests/smoke.sh
```

Install the local compiled script as `plak`:

```bash
./install.sh --dev
```

See [docs/homebrew.md](docs/homebrew.md) for the tag-driven release flow and tap maintenance.

## Project Structure

```text
main              # globals, help, OS detection, command router
shared/           # shared UI and validation helpers
commands/         # command modules
compile.sh        # builds plak.sh
plak.sh           # compiled distributable script
install.sh        # local installer
```

## Commands

```bash
plak status
plak version
plak install
plak skill install
plak enable
plak disable
plak reload
plak lookup example.com
plak sandbox create demo
```

Panel, Lookup and Sandbox are optional cloud commands: `plak panel` works with
your connected panel account (`plak panel accounts` lists personal and shared
organizations; use `--account ID` for a shared one; see
[`docs/panel.md`](docs/panel.md); `plak panel domains ...` connects a
Cloudflare account in the browser and lists/claims its domains), `plak lookup` uses the public
`lookup.plak.io` API (no account), and `plak sandbox` creates disposable sites
through `sandbox.plak.io`. A 24h sandbox needs no account; when connected, the
sandbox is linked to the panel and can use extended durations and `sync` (no
delete; see [`docs/lookup.md`](docs/lookup.md) and
[`docs/sandbox.md`](docs/sandbox.md)). A local WordPress site can link to a
sandbox with `plak sandbox link` and move content over HTTPS with
`plak pull <site>` / `plak push <site>`.

The local dashboard at `https://plak.localhost` shows the five most recently
modified sites. Filtering searches **all** local sites. Open **Websites** to
see the full list, then **Manage** to work on a single site. Use **…** for
additional actions, including confirmed deletion.

Site workspaces have their own addresses (`#/site/<name>`). The overview
shows local paths, size, recent backups and links to WordPress or the static
editor. Individual sections such as `#/site/<name>/logs` and
`#/site/<name>/backups` can be bookmarked. WordPress details load on demand.

Use **Ctrl/⌘ + K** to search. The **?** button opens keyboard preferences
in both the dashboard and [Adminer](adminer-theme/README.md). Single-character
shortcuts and sequences can be disabled separately on each origin.

A WordPress site's detail view also manages plugins and themes: it lists name,
version, status and available updates (special-casing must-use plugins and the
active theme), and lets you activate, deactivate, update and delete. Update
checks against WordPress.org run only when you ask; opening the list never blocks
on a remote query. Invalid actions (deactivating a must-use plugin, deleting the
active theme) are prevented in the UI and refused by the API, which passes
arguments as data and respects the site's runtime.

A WordPress site's detail view also offers day-to-day tooling. **Users** lists
each account with its roles and mints a one-time login link for any of them —
not only administrators; links expire and are consumed on first use. **Cron**
lists scheduled events and runs one event or all due events. **Console** runs
WP-CLI inside the site with arguments passed as data, never as a shell command.

Every site's detail view includes a **diagnostics** panel. **Logs** reads the
shared PHP error log (filtered to the site), `wp-content/debug.log` and the
Caddy access log, with level/search filters, grouped consecutive repeats and
expandable stack traces, reading only the tail of each file. **Traffic**
aggregates the access log into requests, errors, bytes and latency, top paths
and slowest requests over selectable windows, and classifies pages, assets,
admin, AJAX/REST and cron explicitly; these are local request metrics, not
production analytics.

The dashboard **inbox** reads mail captured by Mailpit, globally or filtered by
site, attributing a message to a site by its addresses, subject or snippet.
Opening a message marks it read; read/unread and delete go through Mailpit. The
HTML body is sanitized, inline `cid:` images are resolved to data URIs, and the
body renders in a sandboxed frame whose policy blocks scripts and remote images
until you opt in.

The **backups** panel lists a site's snapshots and creates, restores, deletes
and downloads them, and the dashboard can import a backup archive into a new
site. Snapshot creation, restore and import run as background jobs whose
progress survives a page reload.

The dashboard, Adminer and Mailpit are administrative surfaces: Caddy answers
them only from the local machine (and WSL2's private adapter), and Tailscale
exposes them only from the tailnet's address space. `api.php` repeats the check
in PHP and requires same-origin `Origin`/`Referer` plus a per-install CSRF token
on every mutating request. The Host header is never treated as authentication.

### Sites

```bash
plak add <name> [--static] [--agent|--no-agent]
plak import <name> <backup.zip> [--static] [--yes]
plak delete <name> [--force]
plak rename <old-name> <new-name>
plak list [--totals]
plak login <site> [<user>]
plak wp <site> <wp-cli arguments...>
plak agent <site> [--json]
plak path <name>
plak url <name>
plak edit <name> [--print-url] [--no-open]
plak log [site] [-f]
```

`plak add <name> --static` creates a static site with the default HTML starter at
`public/index.html`. It has no database and no WordPress files.

Static sites get a local **Edit** launcher on the page and can also be opened
with `plak edit <name>`. The editor edits text (bold, italic, underline),
images (URL, alt, upload to `public/uploads/` or drop a file onto an existing
image), links (href and target) and raw HTML, with undo/redo, SHA conflict
checks and backups. It lives in Plak's app directory, not in `public/`, and is
never part of the published site.

Run WP-CLI from any directory using the site's FrankenPHP runtime:

```bash
plak wp my-site plugin list --format=json
plak wp my-site option get siteurl
plak wp my-site core --help
```

Arguments after the site name, including `--quiet`, `--json`, and `--help`,
are forwarded unchanged. Standard input/output, errors and the exit status
are passed through; `plak wp --help` shows Plak's wrapper help. No TTY is needed.

Plak resolves the `wp` executable through symlinks and common shell wrappers
referencing a literal PHAR path (including quoted paths with spaces and `$HOME`).
Wrappers with computed paths that cannot be resolved are rejected with guidance
to put the official WP-CLI PHAR on PATH. This keeps CLI and web on the same PHP.

New WordPress sites use `WP_ENVIRONMENT_TYPE=local` and keep debug logging enabled.
Creation checks every installation stage and cleans up only the directory and
database created by that invocation if provisioning fails. An existing database
is never reused. If only the server reload fails, the completed site is kept and
Plak reports how to retry the reload.

### Agent-ready sites

A new WordPress site becomes agent-ready by default when `wp-mcp-cli` is
installed, so nobody has to remember a flag:

```bash
plak add my-site            # agent-ready when wp-mcp-cli is available
plak add my-site --no-agent # opt out
plak add my-site --agent    # force, even if you want it explicit
```

This installs and activates the **WP-MCP** and **HTML Editor** plugins from
`downloads.plak.io`, sets a standard permalink structure and enables WP-MCP's
abilities (locked to the site's host) so its REST API answers, mints a scoped
WordPress Application Password, registers the site with `wp-mcp-cli` under a
profile named after the site, and verifies that WP-MCP abilities are
discoverable. `plak import` and `plak clone` prepare WordPress sites the same way
(or tell you how), and `plak list` shows which sites are agent-ready. Agent
preparation requires WordPress and cannot be combined with `--static`. The plugins are downloaded with the
`PlakCLI/<version>` User-Agent, so the downloads host can allow Plak through its
firewall without opening the archives to the world. `--agent` requires WordPress
and cannot be combined with `--static`.

`plak install` installs `wp-mcp-cli` and its `jq` dependency alongside Plak, and
`plak skill install` also installs the official wp-mcp skill for the selected
agents. After a successful `--agent` run the site is driven through wp-mcp:

```bash
wp-mcp --site my-site --json discover
wp-mcp --site my-site run wp-mcp/list-directory --input '{"path":"/"}'
```

If preparation fails after the site is created, the site is kept and the failure
is reported as partial. Repair it idempotently (installs/activates the plugins,
rotates the scoped password, refreshes the profile and re-verifies) with:

```bash
plak agent my-site
plak agent my-site --json
```

### Migration

```bash
plak pull [--proxy-uploads] [--dry-run]
plak push [--dry-run]
```

Static sites transfer only `public/`: HTML, CSS, JS, images and fonts. No
database, `private/`, `logs/`, `cache/`, backups or editor files are sent.
`--dry-run` lists the transfer without changing either side. Static pull
mirrors the remote public tree into an existing static site after a local
backup; static push keeps remote-only files and creates a remote backup first.

For WordPress, pull and push ship a self-contained Plak engine to the remote
over SSH and run it there, so the remote needs neither internet access nor a
publicly reachable backup URL. Static transfers use `tar` over SSH. The backup itself travels over SSH. Before touching the remote
database, Plak checks which archive and database tools are available
(`plak.sh/go diagnose` reports the same set) and cancels with an actionable
message when a required tool is missing. The helper and backup are removed on
success and on controlled failures; if removal is impossible, Plak reports the
remote path so it can be cleaned manually.

### Database

```bash
plak db backup
plak db list
```

### Snapshots

```bash
plak snapshot <site> create [--note <text>]
plak snapshot <site> list [--json]
plak snapshot <site> restore <id> [--yes]
plak snapshot <site> delete <id> [--yes]
plak snapshot <site> export <id> [--output <path>]
```

`plak clone <source> <destination>` duplicates a local site into an independent
copy, reading the source database name from its real configuration (not a naming
convention) and rewriting home/siteurl while preserving distinct values and local
ports. Files are copied with copy-on-write when available and a portable copy
otherwise. The clone starts with empty logs and drops exclusive domains and
remote bindings, so it never collides with or deploys to the source's remote. A
failure removes only the resources the clone created.

`plak import` creates a new site from a WordPress backup ZIP, tar.gz or tar
(including Plak exports, Local exports, and hosting backups with a single-site
WordPress tree and one recognisable SQL dump). It refuses path traversal,
ambiguous or missing SQL dumps, existing destinations, and multisite backups,
and rewrites home/siteurl plus the table prefix through the shared migration
engine. A failed import keeps the partially created site for inspection and
tells you how to remove it.

Snapshots are local recovery points of a site's files and database, stored under
`private/snapshots/<id>` with a unique, sortable identifier. Static sites only
capture files. Restoring keeps a safety snapshot of the current state first and
applies the same recoverable database contract as migrations, so a partial
restore is never reported as success. Export produces a portable ZIP.

### Site Configuration

```bash
plak ports [--http PORT] [--https PORT] [--skip-urls] [--dry-run]
plak memory [set <value>] [--yes]
plak directive <add|update|delete|list> [site]
plak mappings <site> [add|remove|list] [domain]
plak proxy <add|list|delete>
```

### Network Access

```bash
plak share [site]
plak lan <enable|disable|status|trust> [site]
plak tailscale <enable|disable|status>
plak wsl-hosts
plak trust
plak update
```

### SSH Remotes

```bash
plak remote list
plak remote add <name> --host <host> --user <user> [--port <port>] [--path <path>]
plak remote connect [name]
plak remote delete <name> --yes
plak remote attach <remote> <site>
plak remote detach <site>
```

`remote add` records an SSH host in `~/.ssh/config` and stores the remote site root (WordPress root or static web root) as `# plak-remote-path: <path>` in the same block. Once `remote attach` binds a remote to a site, `plak push` and `plak pull` skip their interactive prompts.

### Hosts

```bash
plak hosts list
plak hosts add <ip> <domain>
plak hosts delete <domain> --yes
```

`hosts add/delete` creates a timestamped backup next to the hosts file before writing. On `/etc/hosts`, this usually requires `sudo`.

### SSH Keys

```bash
plak sshkey list
plak sshkey view [key-name-or-path]
plak sshkey create
plak sshkey delete
```

## Notes

- Interactive commands require a real terminal because `gum` opens TUI prompts.
- Non-interactive list/status commands fall back to plain output for scripts and tests.
- `plak.sh` is generated from `main`, `shared/`, and `commands/`.
## WordPress core versions and stack health
Component history and selective rollback: [history guide](docs/history.md).

Multisite: see [local network management](docs/multisite.md) for creation,
subsites, network-aware clone/rename and supported boundaries. Linux database
listing and browser CA trust are described in [Linux compatibility](docs/linux-compatibility.md).


```bash
plak add compatibility --wp-version 6.8.1
plak add development --wp-version nightly
plak core list                    # Installed versions; works offline
plak core compatibility --check   # Also query published WordPress.org version
plak core update compatibility --version 6.8.2
plak core update compatibility --version 6.8.1 --allow-downgrade
plak core update --all --version 6.8.2
plak health
plak health opcache --json
```

Core updates retain `wp-content` and `wp-config.php`, run the database schema
update and report the effective version. Snapshot first: neither failed updates
nor downgrades automatically restore the database. Nightly/development-build
transitions also require `--allow-downgrade` because their direction may be unknown.
Batch updates report each site and return failure if any site fails. Remote
version checks have a 10-second timeout; an offline check still shows local
versions, but updating to `latest` requires resolving the published release.

See [stack health](docs/health.md) for OPcache tuning and the pending live HTTP/2
evaluation. Run `plak reload` after upgrading to deploy the web-process probe.

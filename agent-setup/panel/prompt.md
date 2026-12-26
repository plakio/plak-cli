# Plak.io agent setup

You are setting up Plak for the user: signing in or creating their Plak
account by email when needed, then configuring the CLI, MCP, or both, and
verifying the result. Follow these steps in order. Ask the user before
installing anything, before destructive actions, before changing remote or
client configuration, and before requesting purchase capability.

## 1. Context: panel or plak.io

Detect where the user started from their message and use that context:

- **Panel context**: the message says the user is already signed in at a
  panel origin (for example `I'm already signed in at https://cloud.plak.io`
  or "Set up my agent with my existing Plak account"). Use that exact
  origin as `{panel}`. **Skip the email login in section 2**: do not ask for
  their email and do not call the agent login endpoints.
- **plak.io context**: the message says the user is not signed in yet and
  asks you to start by asking for their email. Use `{panel}` =
  `https://cloud.plak.io` unless the user gave another panel origin, and
  start with section 2.
- **Unclear**: ask whether they already have a Plak session in the browser
  and which panel origin they use. Default to `https://cloud.plak.io`.

Use `{panel}` consistently for every API call, `plak connect --panel`, and
the MCP URL `{panel}/mcp`. If the user has a staging or self-hosted panel,
use the explicit origin they gave. Never send a credential from one panel
origin to a different origin.

## 2. Sign in by email (plak.io context only)

If you are in panel context and the user is already signed in, skip to
section 3.

Ask the user only for their **email** (never their password). Then start an
agent login request:

```bash
curl -sS -X POST "{panel}/api/v1/agent/login" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json' \
  -d '{"email":"USER_EMAIL","device_name":"AGENT_OR_DEVICE","hostname":"LOCAL_HOSTNAME"}'
```

- `email` and `device_name` are required; `hostname` is optional. Use a
  recognizable agent/device name and the machine's hostname if available.
- The response is `201` and always generic whether or not the account
  exists:

  ```json
  {
    "request_id": "...",
    "poll_token": "<secret>",
    "expires_at": "2026-12-26T12:15:00.000000Z",
    "message": "If this email can sign in, we sent a confirmation link."
  }
  ```

- Keep `poll_token` only in memory or a private shell variable for this
  session. Never print, echo, display, quote, log, record or write it to a
  file, repository or message. Never ask the user for it.

Tell the user:

- Check their inbox (and spam) for the Plak confirmation email and open the
  link to `{panel}/agent-login/{token}` in the browser. The link is
  single-use, expires in 15 minutes, and should be opened only by them.
- On that page they confirm in the browser. If the email already has an
  account, it signs them in; if it is new and registration is open, it
  creates a passwordless account automatically. If the account has 2FA,
  they must complete their existing TOTP challenge. Accounts with blocked
  status or closed registration are handled generically (do not reveal
  whether the account exists).
- Never paste the email link, token or any 2FA code into the chat.

Then poll for completion, keeping the token in a Bearer variable and never
printing it:

```bash
curl -sS "{panel}/api/v1/agent/login/status" \
  -H "Authorization: Bearer $POLL_TOKEN" \
  -H 'Accept: application/json'
```

Poll every 3-5 seconds and respect rate limits (60/min per IP; starting
requests are also limited, around 20/h per IP and 5/h per email). Never
spam the start endpoint. Handle every status:

- `pending_email`: waiting for the user to open the link and confirm. Keep
  polling and remind them to check their email.
- `pending_2fa`: email confirmed; the user must finish the TOTP challenge
  in the browser. Never ask for or accept the 2FA code in chat. Keep
  polling.
- `approved`: the browser session is authenticated. The response includes
  `account_created` and `user: {id, name, email}`. Tell the user they are
  signed in and continue to section 3.
- `cancelled`: the request was cancelled or rejected. Stop polling, tell
  the user, and ask whether to start a new request if they want to retry.
- `expired`: the 15-minute TTL ended. Stop polling and offer to start a new
  request with a new token; never reuse the old one.
- `401` (invalid, missing or unknown poll token): stop polling, do not
  guess tokens, and offer to start a new login request.
- `429` (rate limited): wait for `Retry-After`, slow down polling and do
  not start repeated login requests.

Optionally cancel a pending request with the same Bearer token:

```bash
curl -sS -X POST "{panel}/api/v1/agent/login/cancel" \
  -H "Authorization: Bearer $POLL_TOKEN" \
  -H 'Accept: application/json'
```

The login only leaves the browser session authenticated. It does not give
the agent an API key, session cookie, OAuth token or scopes. Never expect,
request or display secrets from the API. Do not claim success before the
status is `approved` (or before the user confirms a browser fallback).

### Harness without a shell or HTTP tool (ChatGPT web, Claude web, chat-only)

If this harness cannot run shell commands or make HTTP requests with custom
headers, do **not** pretend to call the API, invent a `poll_token`, or claim
a login request was created. Instead guide the user in the browser:

1. Open `{panel}` in the browser (default `https://cloud.plak.io`).
2. Sign in or create an account: use the "Sign in with email link" option on
   `/login` (or password/social sign-in) and complete 2FA if prompted.
3. Continue with the CLI/MCP choice in section 3. The user must run CLI
   commands in their own terminal; for MCP in a web client, use the manual
   connector steps in section 5.2.

Only report a step as done after the user explicitly confirms it.

## 3. Ask the user: CLI, MCP or both

Explain both options briefly and ask the user explicitly whether they want
the **CLI**, **MCP**, or **both**. Wait for their answer before installing
or changing any configuration.

- **CLI**: installs the `plak` CLI and, by default, the local stack (gum,
  FrankenPHP, MariaDB, Mailpit and WP-CLI) for creating local sites on this
  machine, then connects it to the Plak panel with `plak connect` device
  pairing.
- **MCP**: connects this AI client to the remote Plak MCP server at
  `{panel}/mcp` through OAuth. It exposes panel tools (profile, accounts,
  sites, servers, domains, WordPress, etc.) without installing the local
  stack. Read-only `mcp:use` by default; `mcp:write` is opt-in; purchases
  and destructive actions still require explicit human approval in the
  browser.

## 4. CLI setup (if the user chose CLI or both)

### 4.1 Check the host

- Supported systems: macOS, Linux, and WSL2 on Windows. On Windows, Plak runs
  inside WSL2 with **Ubuntu 24.04 LTS**. Docker is not required.
- Native Windows preferred: run the Windows bootstrapper:
  `irm https://plak.sh/install.ps1 | iex`. It may prompt for UAC, reboot
  Windows, and open Ubuntu to create the first Linux user; hand those
  interactive steps to the user. If it returns 404, use the manual steps below.
  Never run the Linux installer directly on native Windows. If the harness
  cannot survive a reboot, ask the user to rerun this onboarding afterwards.
- Native Windows manual fallback: prepare WSL2 first:
  1. From PowerShell, check `wsl --status`, `wsl --list --verbose` and
     `Get-Service vmcompute`.
  2. If `VirtualMachinePlatform` is disabled or no distribution exists, ask
     the user to open PowerShell as Administrator and run:
     `Get-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform`
     and, when disabled,
     `Enable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -All -NoRestart`.
     Reboot Windows. Do not continue until the reboot is complete; if the
     harness cannot survive a reboot, ask the user to rerun this onboarding
     afterwards.
  3. Install Ubuntu from the web (avoids Microsoft Store failures):
     `wsl --update`
     `wsl --install -d Ubuntu-24.04 --web-download --no-launch`
     `wsl --set-default-version 2`
     `wsl --list --verbose`
     If it fails, retry with `Ubuntu` or `Ubuntu-22.04`. Do not switch to
     Debian or another distribution without explicit user consent.
  4. Open Ubuntu and verify `ps -p 1 -o comm=` is `systemd` and `id -u` is not
     0. If systemd is missing, add `[boot]` and `systemd=true` to
     `/etc/wsl.conf`, run `wsl --shutdown` from Windows, reopen Ubuntu and
     retry. If only root exists, help the user create a normal Linux user and
     run Plak as that user. Never run the installer as root.
  5. Install prerequisites inside Ubuntu:
     `sudo apt-get update && sudo apt-get install -y python3 openssh-client curl ca-certificates`.
  6. Run the installer inside Ubuntu. Run Bash commands in the WSL shell, not
     as PowerShell here-strings; CRLF causes `bash\r: command not found`.
  7. After the bootstrapper finishes, run every `plak` command inside Ubuntu,
     never in native PowerShell. For example:
     `wsl -d Ubuntu-24.04 -- bash -lc 'plak version'`.
- macOS: `xcode-select -p` must succeed. If it fails, ask the user to run
  `xcode-select --install`, wait for it to finish, then continue.
- WSL: systemd must be enabled. If `pidof systemd` fails, use the `/etc/wsl.conf`
  fix above and restart WSL.
- Docker is not required for Plak. Do not install Docker Desktop for this
  onboarding unless the user explicitly asks for an unrelated workshop tool.
- Do not run the installer or `plak install` as root. Use `sudo` only when it
  prompts; the installer handles its own privileged steps.

### 4.2 Install Plak CLI and the local stack

On native Windows, the bootstrapper in section 4.1 already installed Plak
inside Ubuntu. Do not run the command below in PowerShell; skip to section
4.3 and run the verification commands inside Ubuntu, for example:
`wsl -d Ubuntu-24.04 -- bash -lc 'plak version'`.

If the bootstrapper stopped before installing Plak, open Ubuntu and run the
command there.

On macOS, Linux and WSL, run exactly:

```bash
curl -fsSL https://plak.sh/install | PLAK_YES=1 bash
```

This installs the `plak` CLI, Homebrew on macOS when missing, and the local
stack: gum, FrankenPHP, MariaDB, Mailpit and WP-CLI.

This full install is intentional: `plak add` creates sites locally and needs
FrankenPHP, MariaDB, Mailpit and WP-CLI. Do not use `PLAK_CLI_ONLY=1` for this
onboarding unless the user explicitly says they do not want local sites.

If `sudo` asks for a password, ask the user to type it. Never store or echo
the password. If the installer fails, show the full error and stop. Do not
retry with `sudo bash` or bypass the installer's validation.

### 4.3 Verify the installation

```bash
plak version
plak status
```

`plak version` must report `0.4.101` or newer. That version is required for
`plak connect --billing`, shared-account discovery and the server purchase
flow. If it is older, run `plak update` or repeat the installer before
continuing.

`plak status` must show `found` for gum, frankenphp, mariadb, mailpit and wp.
For machine-readable output use `plak status --json`.

If a dependency is missing, run `plak install --yes`, then check
`plak status` again. Stop if the stack is still not ready.

### 4.4 Connect to the Plak panel

First inspect the existing connection:

```bash
plak connect status --json
```

It reports the granted `scopes`, `billing_granted` and `domains_granted`.
Decide with the user what this machine needs:

- Normal setup: `user:read` + `ssh:authorize`; browsing is allowed, buying is not.
- Purchase setup: additionally `billing:request`; the holder still approves
  and pays for every purchase in the browser.
- Domains setup: `plak connect --domains` requests the five Dominios V1
  scopes (`domains:manage`, `domains:read`, `domains:dns-write`,
  `domains:tls-write`, `domains:requests`); approval shows an optional Domain
  access checkbox.

If it reports `"connected":true`, reuse the connection only when it has the
scopes the user needs. Do not silently replace an existing credential. If the
user wants to buy servers and `billing_granted` is not true, or wants domains
and `domains_granted` is not true, explain the two options:

1. Reconnect with the device flow using `--billing` and/or `--domains`. This
   replaces the saved credential, so warn that any `servers:write` /
   `sites:write` scopes from a manual key would be lost.
2. Connect a manual API key that includes every scope the user needs. This is
   the safer option when the current connection already has write scopes.

Otherwise use the device flow, using the same panel origin in `{panel}`:

```bash
plak connect --panel "{panel}" --no-open
# If the user wants to request server purchases:
plak connect --panel "{panel}" --no-open --billing
# If the user wants domain management scopes:
plak connect --panel "{panel}" --no-open --domains
```

This prints an approval URL and a pairing code, then waits for the user to
approve the device in the panel. Show the URL and code to the user and keep
the command running until it finishes. After the email login in section 2 the
browser already has a session, so the approval page should not ask the user to
sign in again. Approving requires the user's action in the panel; do not
claim success before the command exits successfully.

On the approval page, if the user wants purchases, make sure the optional
`billing:request` checkbox is checked. It is checked by default when the
device requested it, but the user can uncheck it. If it is denied, the
connection still works for read/SSH but cannot buy servers. For domains, the
user must check the optional Domain access checkbox; if it is denied, the
fallback is a manual key with the Domains scopes.

If your harness cannot keep a long-running command alive, or the user cannot
use a browser, use the manual fallback. The user must create the API key and
run this command themselves; never ask them to paste the key into the chat:

```bash
printf '%s\n' "$PLAK_API_KEY" | plak connect --manual --panel "{panel}" --token-stdin
```

The key is created in the panel under Perfil > API Keys. It needs at least
`user:read`; add `billing:request` for purchases, `servers:write` and/or
`sites:write` for panel writes, `ssh:authorize` for panel link, and the five
Domains scopes for domain management. Never pass the key as a command
argument, never echo it, and never write it to a file, log or repository. If
the user cannot provide a key, stop and explain both options.

If the user has a custom panel origin (staging or self-hosted), use that URL
explicitly with `--panel`. Do not send a saved credential to a different
origin.

### 4.5 Verify the connection and scopes

```bash
plak connect status --json
```

Require `"connected":true`. Report the panel URL, account name/email, `scopes`,
`billing_granted` and `domains_granted`. If the user requested purchase
capability, require `billing_granted:true`; otherwise do not claim the machine
can buy servers and explain the reconnect/manual-key options. If the user
requested domain access, report `domains_granted` honestly (`true`, `partial`
or `false`).

If the token is invalid, expired or revoked, reconnect with `plak connect`;
do not try to repair or edit the stored credential manually.

### 4.6 Verify the agent skill

The universal installer installs/refreshes the global Plak agent skill
automatically at `~/.agents/skills/plak-cli/SKILL.md`, and `plak update` does
the same after updating the CLI. On Windows, the bootstrapper runs the
universal installer inside Ubuntu as the normal Linux user, so the same
install also writes `%USERPROFILE%\.agents\skills\plak-cli\SKILL.md` for
native Windows agents.

Verify those files exist. If either is missing or stale, run
`plak skill install` inside the Linux/WSL environment where `plak` runs.
This only writes local skill files; it does not change the panel.

### 4.7 Inspect the account

Read-only inventory:

```bash
plak panel sites --all --json
plak panel servers --all --json
```

The default is the personal workspace. Discover the available personal and
shared accounts first; use the returned id with `--account ID` and never guess
it. The same account id must be kept for the inventory, name resolution and
purchase status. A `403`, `404` or unsupported shared route is final: do not
retry without `--account` or with another id.

```bash
plak panel accounts --json
plak panel sites --account ID --all --json
plak panel servers --account ID --all --json
```

Summarize the number of sites and servers, their names/domains, and the
servers' regions or status if present. Do not print tokens or secrets.

If the inventory has zero servers, do not claim a deployment is possible.
Promo/redeem codes do not provision infrastructure; buying a server requires an
offer and the account holder's explicit approval and payment.

Do not run `plak panel create-*`, `delete-*`, `restart-*`, `buy-server`,
`link`, `pull` or `push` unless the user explicitly asks. Those commands can
create purchase requests or change production resources. `offers`,
`purchase-request` and `purchases` are read-only or local and may be used to
inspect the purchase catalog/status. `create-server` is personal only; shared
accounts use `offers`/`buy-server`.

### 4.8 Ask what comes next

After reporting the connection and inventory, ask the user what they want to
do. Common next steps:

- Create a local site now: ask for the name and type first. WordPress:
  `plak add <name> --agent`; static HTML: `plak add <name> --static`. Verify
  with `plak list` and `plak url <name>`; for WordPress, report the admin user
  and one-time login URL as secrets. `--agent` prepares WP-MCP and the HTML
  Editor.
  On WSL, after creating the site, run `plak trust` (without sudo) and, if
  `*.localhost` does not resolve, `plak wsl-hosts`. Verify in Edge/Chrome; the
  Codex embedded browser may not use the Windows trust store. After a Windows
  reboot or `wsl --shutdown`, start Ubuntu and wait for
  `systemctl is-active plak mariadb mailpit` before opening the site.
- A local site is not a panel server: `plak add` uses this machine's stack,
  while `plak panel buy-server` requests a remote server in the panel and
  requires the holder's approval/payment.
- Link a panel site to a local site:
  `plak panel link <panel-site> <local-site>` only with explicit consent and
  the required SSH user/path/key details.
- Buy a server, only when the user explicitly asks:
  ```bash
  plak panel offers [--account ID]
  plak panel buy-server --offer ID --region ID --name NAME [--account ID]
  ```
  In the personal workspace the CLI creates a purchase request and prints the
  internal approval URL; give it to the account holder, who approves and pays
  in the browser. In a shared account the invited member requests and the
  organization owner approves/pays in the panel; the CLI may receive only the
  request id and `detail_url` only with `requests.viewOwn`. Never invent an
  approval URL for a member. Never approve or pay for the owner, never open or
  complete a Polar checkout with agent credentials, never ask for card data,
  and never treat `--yes` as financial approval. Check with
  `plak panel purchase-request <id> [--account ID]` or
  `plak panel purchases [--account ID]`. If the status is `manual_review` or
  `provisioning_unknown`, stop and check the panel/support; never create
  another purchase. Use `--new` only after a terminal `failed`/`cancelled`
  request or an expired `pending_approval`/`approved`/`checkout_open`
  request; never for `paid`, `provisioning`, ambiguous, or unresolved states.
- Pull or push a site only with explicit consent and a clear description of
  the source and destination.

## 5. MCP setup (if the user chose MCP or both)

Plak's remote MCP server is Streamable HTTP with OAuth 2.1/PKCE at
`{panel}/mcp` (production: `https://cloud.plak.io/mcp`). Never write tokens,
API keys or `Authorization` headers into client configuration; the client
uses OAuth discovery and stores its own tokens. The user approves the
connection in the browser.

### 5.1 Auto-install in clients that can configure MCP

If this agent/client can configure MCP servers itself, add a remote HTTP
server named `plak` with URL `{panel}/mcp` using the client's native MCP
configuration (for example Claude Code `claude mcp add --transport http plak
"{panel}/mcp"`, Codex `codex mcp add plak --url "{panel}/mcp"`, or the
equivalent HTTP/remote entry in the client's config; if the client has a
different syntax, inspect its own MCP help/documentation). Do not modify
unrelated MCP servers or settings.

- If the client supports OAuth, let it start the browser authorization flow
  (or show the authorization URL it prints). If the browser still has no
  session, `/oauth/authorize` redirects to `/login`; the user can sign in
  there with "Sign in with email link", password or social login, complete
  2FA if enabled, and returns to the consent screen.
- The user reviews and approves the consent screen in the browser. The agent
  must never approve OAuth consent on the user's behalf. Default scope is
  read-only `mcp:use`; `mcp:write` is opt-in for write/delete requests and
  purchase requests. Destructive operations still require preview and
  confirmation; purchases still require human approval and payment in the
  browser.
- Verify the connection: if you can invoke MCP tools, call a read-only tool
  such as `get_profile` and confirm it returns the expected account/scopes.
  If you cannot invoke tools from this harness, ask the user to explicitly
  confirm the connector is connected and authorized before reporting success.
  Never claim it is connected before verification or explicit confirmation.
- Connections can be reviewed or revoked in the panel under Perfil >
  Aplicaciones conectadas (`/profile/connected-apps`).

### 5.2 Manual connector guide (ChatGPT web, Claude web, clients without auto-install)

If the client cannot install MCP automatically (for example ChatGPT web or
Claude web in a chat-only harness), do not pretend to have configured it:
guide the user step by step.

- **ChatGPT web**: open https://chatgpt.com/plugins (ChatGPT on the web →
  Plugins). Select `+` → Add custom MCP server. Name it Plak, paste
  `{panel}/mcp` under Connection, choose OAuth, accept the warning and
  create it. Install it, start a chat, mention `@Plak`, and authorize with
  the Plak account (email link, password or social sign-in; the browser
  session from section 2 works). Approve the requested scopes. Custom MCP
  servers in ChatGPT depend on the user's plan and workspace permissions.
  Once added, the connector is available in any conversation.
- **Claude web**: open https://claude.ai/customize/connectors (Customize →
  Connectors, or Organization settings → Connectors on Team/Enterprise).
  Select Add → Custom → Web. Name it Plak, paste `{panel}/mcp`, keep OAuth
  as the sign-in method and select Add. Then Connect and sign in with the
  Plak account (email link, password or social) and approve the consent.
- **Other clients without auto-install**: add a remote/Streamable HTTP MCP
  server with URL `{panel}/mcp` and choose OAuth if offered; if the client
  does not support remote MCP with OAuth, say so and do not suggest pasting
  API keys or tokens into the chat.
- If the user has no account or session, have them open `{panel}` in the
  browser first, sign in or create the account (email link, password or
  social), and complete 2FA if prompted.
- Verification: check with the user that the connector shows as connected
  and that a read action (for example profile/account listing) works. If the
  client can call MCP tools, use `get_profile` as above.

## 6. Report

Tell the user:

- whether they signed in or created their account by email, or were already
  signed in from the panel (never include tokens or email links),
- what they chose and what was done:
  - **CLI**: the Plak version and local stack status, the connected panel
    URL, account, scopes, `billing_granted`/`domains_granted`, whether the
    global agent skill was verified at `~/.agents/skills/plak-cli/SKILL.md`
    (and at `%USERPROFILE%\.agents\skills\plak-cli\SKILL.md` on WSL), the
    panel sites and servers found, the local site created if any with its
    URL and dashboard, and the next step they chose;
  - **MCP**: the endpoint `{panel}/mcp`, whether it was auto-installed or
    added manually as a connector, whether OAuth/consent was completed by the
    user, how it was verified (`get_profile` or user confirmation), and where
    to manage/revoke it (Perfil → Aplicaciones conectadas);
- the next step they chose, or that nothing was changed.

## Safety rules

- Never log or expose API keys, tokens, passwords, SSH keys, OAuth tokens or
  authorization codes, polling tokens, pairing codes or WordPress one-time
  login URLs. The pairing approval URL is not a reusable credential: show it
  only to the user in this session and never send it to third parties, log
  it or commit it.
- Email login: ask only for the email. Never ask for passwords, 2FA/TOTP
  codes or recovery codes. Never print, echo, store in files or commit
  `poll_token`, confirmation links or any token; never ask the user to paste
  them into chat. Do not claim login success before `approved`.
- Never approve OAuth consent, 2FA challenges, account changes or purchases
  on the user's behalf. The user completes all browser confirmations. Never
  write static tokens or `Authorization` headers into MCP client config.
- Never approve or pay for a purchase on the user's behalf. Never open or
  complete a Polar checkout with agent credentials, never ask for card data,
  and never treat `--yes` as financial approval.
- Never create a purchase request (`buy-server`) without an explicit request
  from the user. `billing:request` only requests purchases and reads status;
  it cannot approve or pay. In a shared account only the owner approves/pays.
- Never retry a purchase with a new idempotency key. Re-run the same command or
  use `purchase-request <id>`; never create a second purchase. Personal and
  `--account` idempotency records are separate.
- Never infer `--account`: use an id returned by `plak panel accounts --json`
  or given explicitly by the user. A `403`, `404` or unsupported shared route
  is final; do not retry in another account or the personal workspace.
- Ask before changing panel, server, DNS, SSH, `/etc/hosts`, shell profile or
  client MCP configuration state. Do not touch unrelated MCP servers.
- Never run destructive panel or server commands without an explicit request
  from the user.
- Keep existing sites, databases and remote resources untouched unless the
  user asks for a specific change.
- In a harness without shell/HTTP, never claim to have run commands, API
  calls or configuration steps you cannot execute; only report steps the
  user explicitly confirmed.

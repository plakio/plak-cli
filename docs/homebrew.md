# Homebrew Distribution

Plak is distributed through the `plakio/homebrew-tap` repository. Users install it with:

```bash
brew install plakio/tap/plak-cli
```

## Publication model

Publishing Plak CLI is **tag-driven**: the Git tag is the source of truth and the only distribution channel. A GitHub Release page is generated automatically for notes; it is not used by Homebrew, `install.sh` or `plak update`.

1. `scripts/release.sh` bumps `PLAK_VERSION`, compiles, tests, commits, and pushes `main`.
2. It creates and pushes tag `v<version>`.
3. The tag starts `.github/workflows/notify-homebrew-tap.yml`, which dispatches `new-release` to the tap.
4. The tag also starts `.github/workflows/release-notes.yml`, which creates a GitHub Release for that tag with generated notes.
5. The tap downloads the tag archive, calculates its SHA-256, generates and tests the formula on macOS, and pushes the formula update.

The universal installer (`install.sh`, served by `https://plak.sh/install`) and `plak update` are independent of the Homebrew flow, but they publish from the same Git tags. Both use the **stable channel**:

1. Resolve the newest stable tag from the GitHub tags API (`https://api.github.com/repos/plakio/plak-cli/tags`).
2. Download `https://raw.githubusercontent.com/plakio/plak-cli/<tag>/plak.sh` for that exact tag.
3. Validate that the file is the compiled Bash script, that its embedded `PLAK_VERSION` matches the tag, and that it reports `plak v<version>`.
4. Stage it on the destination filesystem and rename it into place only after validation.
5. On macOS a full install resolves Homebrew before choosing the destination: it reuses an existing Homebrew even when it is not on `PATH`, asks before installing it when missing, installs the Xcode Command Line Tools it requires (waiting for Apple's GUI installer), and persists `brew shellenv` for new shells. The CLI then goes into Homebrew's bin directory. CLI-only installs skip this step. If Homebrew cannot be set up, an interactive run offers to install only the CLI instead of leaving nothing installed.
6. Optionally run `plak install` to install the local stack. The CLI is already in place at this point, so a stack failure never invalidates the installed executable.
7. The universal installer and `plak update` install/refresh the global Plak agent skill at `~/.agents/skills/plak-cli` (set `PLAK_INSTALL_SKILL=0` to opt out). On WSL, `global` also writes the Windows user-profile copy.
8. `plak update` refreshes the local UI (dashboard, HTML editor and Adminer theme) through `plak reload`, so the new design appears without a separate command. The refresh also runs when the runtime or Adminer checks are skipped, and the dashboard sends `Cache-Control: no-store` so a normal reload cannot reuse the previous design.

### Homebrew ownership of the CLI

When the formula owns `$(brew --prefix)/bin/plak`, `plak update` must not replace that path. Replacing Homebrew's symlink with a regular file leaves the new keg in the Cellar while the old standalone script keeps shadowing it, and the next `brew upgrade` fails at the link step. `plak update` therefore hands the CLI update to Homebrew: it repairs the keg link if needed, runs `brew upgrade plak-cli` (`--yes` in non-interactive runs) and then refreshes the UI. The universal installer refuses to replace a Homebrew-owned destination.

The formula declares `link_overwrite "bin/plak"`, so a `brew upgrade` can recover from an older standalone copy that already replaced the symlink: Homebrew backs the file up and links the new keg. If the installed keg is already current but `bin/plak` is still a regular file, repair it once with `brew link --overwrite plak-cli`.

Homebrew only auto-overwrites a conflicting file when it is owned by the same user as the `brew` executable. If an older `sudo plak update` left a root-owned `bin/plak`, `brew upgrade` reports the executable as shadowed instead of replacing it. Repair that case with `brew link --overwrite plak-cli`; if the prefix is not writable, remove the file with `sudo` first and link again.

Homebrew's post-install sandbox cannot write to the user's home, so the formula cannot run `plak reload` or install the global skill itself. `plak update` covers that gap by running `brew upgrade`, refreshing `~/.agents/skills/plak-cli` and then `plak reload` in one command. For a direct `brew install`/`brew upgrade`, the formula caveat tells the user to run `plak skill install global`; the manual UI path remains `brew upgrade plak-cli` followed by `plak reload`. The dashboard, editor and Adminer files are generated in `~/Plak/App/gui`.

Non-interactive runs use `PLAK_YES=1` (or `--yes`). They install Homebrew on macOS when it is missing, pass `--yes` to `plak install`, and do not prompt. Apple's Command Line Tools installer needs a GUI session, so install them first with `xcode-select --install` on a fresh Mac. `PLAK_CLI_ONLY=1` (or `--cli-only`) keeps the CLI-only behavior.

A download, API, or validation failure leaves the current executable untouched. There is deliberately **no fallback to `main` and no `releases/latest` lookup**.

### Stable channel selection rules

- Only `vMAJOR.MINOR.PATCH` tags are eligible. The highest numeric version wins, regardless of the order returned by the API.
- Prereleases (`-rc1`, `-beta`), build metadata (`+build`), tags without the `v` prefix, non-semver names, and tags with leading zeroes are ignored.
- The tag and the embedded `PLAK_VERSION` must match. A mismatch is an error.
- Network failures, API errors, rate limits, missing tags, invalid or incomplete downloads, and permission-setting (chmod/staging) failures stop with an actionable message. They never install `main` or an arbitrary commit, and they do not silently fall back to an older tag when the selected tag's artifact is missing or invalid.
- `GITHUB_TOKEN` or `GH_TOKEN` is used when present to raise the unauthenticated GitHub API rate limit. The token is only sent to `api.github.com`.
- Downloads and staging use `mktemp` with unique names. Downloads are mode 0600 and the installed script is mode 0755. Temporary files are removed on success, error, and interruption; concurrent runs do not share paths.
- `PLAK_INSTALL_URL` remains an explicit override for tests and advanced/offline use. It is not the stable channel and does not trigger an implicit fallback.

The resolver and installer use Bash 3.2-compatible constructs and tools available on Linux and macOS. The default install location is `/usr/local/bin`, except on macOS arm64 when `/opt/homebrew/bin` is already on `PATH` (that is, Homebrew is set up for the current shell), in which case the Homebrew directory is used. Set `PLAK_INSTALL_DIR` to override the destination. If the chosen directory is not on `PATH`, the installer prints the exact `export PATH=...` line needed to make `plak` available.

Homebrew and the universal channel deliver the same code for the same tag: Homebrew downloads the tag archive and runs `compile.sh`; the universal channel downloads the committed `plak.sh` from that tag. `scripts/release.sh` compiles and commits `plak.sh` before creating the tag, so both artifacts come from the same compiled source.

The GitHub Release page is generated by `.github/workflows/release-notes.yml` for visibility and notes. GitHub's generated notes list merged pull requests; when a release has only direct commits, the workflow falls back to the commit list. It is not a distribution channel: Homebrew, `install.sh` and `plak update` continue to resolve Git tags. If the notes workflow fails, the tag and the Homebrew update are unaffected; rerun the workflow.

Historical note: the `v0.4.67` GitHub Release page was removed when the project was tags-only. Release pages are now generated for notes from the tag; the tag and its source archive remain the source of truth.

## Automated Release Flow

Use `scripts/release.sh` from the `plak-cli` repository root. Only this repository needs to be cloned locally.

To auto-increment the patch version from `PLAK_VERSION`:

```bash
./scripts/release.sh --yes
```

To release an explicit version:

```bash
./scripts/release.sh 0.4.54 --yes
```

The script:

1. Updates `PLAK_VERSION`.
2. Compiles the Bash and Go distributions.
3. Validates shell syntax and runs smoke tests.
4. Commits the version bump and pushes `main`.
5. Creates and pushes tag `v<version>`.

The tag starts `.github/workflows/notify-homebrew-tap.yml`, which sends a `new-release` repository dispatch event to `plakio/homebrew-tap`. The tap then downloads the tag archive, calculates its SHA256, generates and tests the formula on macOS, and pushes the formula update. The same tag starts `.github/workflows/release-notes.yml`, which creates the notes-only GitHub Release.

The `plak-cli` repository requires an Actions secret named `TAP_DISPATCH_TOKEN`. It must be a fine-grained token limited to `plakio/homebrew-tap` with `Contents: Read and write` permission.

The tag is the publication step. The release-notes workflow creates a supplementary GitHub Release page with generated notes; it does not gate the tag, Homebrew, `install.sh` or `plak update`.

## Recovery

If the tag exists but the tap workflow did not start, resend the notification without creating another tag, release, or version:

```bash
gh workflow run notify-homebrew-tap.yml \
  --repo plakio/plak-cli \
  --field version=v0.4.54
```

Monitor the run with:

```bash
gh run list --repo plakio/homebrew-tap --workflow update-formula.yml
```

The release tag is the source of truth. Do not manually edit the formula before the tag exists. Do not create a GitHub Release page to trigger the tap update; the tag does that. If the release-notes workflow did not run, rerun it with:

```bash
gh workflow run release-notes.yml --repo plakio/plak-cli --field tag=vX.Y.Z
```

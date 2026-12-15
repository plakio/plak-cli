<p align="center">
  <h2 align="center">Plak for Adminer</h2>
</p>

<p align="center">
  A <a href="https://plak.sh">Plak</a>-native skin for <a href="https://www.adminer.org/">Adminer</a>, matching the local-site landing page and dashboard.
</p>

## About

The Plak shell uses DM Sans for navigation, controls and headings, and IBM Plex
Mono for identifiers and SQL. It starts in light mode. The theme switcher
stores the selected appearance in `plak-adminer-theme` on the Adminer origin.

## Features

- Filter the database or table directory. The row filter searches the current
  page. Use **Columns and filters** to query the database through Adminer.
- Search with **Ctrl/⌘ + K**. Open **?** to disable `/`, `?` and `T`.
- Use **Menu width** to set or reset the sidebar (180–480 px) without dragging.
  The separator supports Left/Right, Shift for single pixels, Home/End and
  Enter to reset. Drag and double-click are supported too. The setting is
  stored in `plak-adminer-menu-width`.
- On narrow screens the entire drawer scrolls. Close it with the close
  button or Escape. Wide data grids scroll independently of the page.
- Native session URLs, database selector, SQL editor, language selector and
  bulk-operation forms remain owned by Adminer.

## Usage

`deploy_adminer_theme` in `shared/site/runtime` installs `adminer.css` and
`adminer.js` next to the local Adminer entry point. `Adminer::head()` loads the
script using Adminer's CSP nonce. `compile.sh` embeds the WOFF2 files and
licenses from `fonts/` into `plak-fonts.css`, served locally by both tools.

For another host, use the CSS and JS as the visual reference. The
`localContext()` function, `.plak-local-context` styles, LOCAL pill, dashboard
return URL and local logout handling belong to the local installation.
Supply the host's own session UI and set `--context` to its bar height. Keep
authentication, authorization and session termination in the host application.

## Compatibility

- Tested with Adminer 5.4.2 and 6.3.2 (MariaDB).
- Modern browsers supporting native dialogs, `inert`, `:has()` and pointer events.

## License

MIT.

## Credits

- [Adminer](https://www.adminer.org/) — database management in a single PHP file.
- [Plak](https://github.com/plakio/plak-cli) — local WordPress development.

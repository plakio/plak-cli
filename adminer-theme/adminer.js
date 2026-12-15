/* Plak DB. Enhance the native Adminer 5/6 controls, forms and per-session URLs. */
(function () {
  'use strict';

  const html = document.documentElement;
  const KEY_THEME = 'plak-adminer-theme';
  const KEY_WIDTH = 'plak-adminer-menu-width';
  const KEY_SHORTCUTS = 'plak-adminer-single-keys';
  const MIN_W = 180, MAX_W = 480;
  const mobile = matchMedia('(max-width: 960px)');
  const $ = (selector, root = document) => root.querySelector(selector);
  const all = (selector, root = document) => Array.from(root.querySelectorAll(selector));

  function read(key) {
    try { return localStorage.getItem(key); } catch { return null; }
  }
  function save(key, value) {
    try {
      if (value === null) localStorage.removeItem(key);
      else localStorage.setItem(key, value);
    } catch {}
  }

  // Restore preferences before the first paint, including on a slow connection.
  if (!html.dataset.theme) html.dataset.theme = read(KEY_THEME) === 'dark' ? 'dark' : 'light';
  const saved = Number(read(KEY_WIDTH));
  if (saved >= MIN_W && saved <= MAX_W) html.style.setProperty('--menu-width', saved + 'px');

  // Adminer translates its own controls. These strings belong to the Plak shell.
  const translations = {
    'Local environment': ['Entorno local', 'Ambiente local', 'Environnement local'],
    'Back to dashboard': ['Volver al panel', 'Voltar ao painel', 'Retour au panneau'],
    'Skip to content': ['Saltar al contenido', 'Pular para o conteúdo', 'Aller au contenu'],
    'Open navigation': ['Abrir navegación', 'Abrir navegação', 'Ouvrir la navigation'],
    'Close navigation': ['Cerrar navegación', 'Fechar navegação', 'Fermer la navigation'],
    'Adminer navigation': ['Navegación de Adminer', 'Navegação do Adminer', 'Navigation Adminer'],
    'Breadcrumb': ['Ruta', 'Caminho', 'Fil d’Ariane'],
    'Switch to light theme': ['Cambiar a tema claro', 'Mudar para tema claro', 'Passer au thème clair'],
    'Switch to dark theme': ['Cambiar a tema oscuro', 'Mudar para tema escuro', 'Passer au thème sombre'],
    'Menu width': ['Ancho del menú', 'Largura do menu', 'Largeur du menu'],
    'Width in pixels (180–480)': ['Ancho en píxeles (180–480)', 'Largura em pixels (180–480)', 'Largeur en pixels (180–480)'],
    'Drag or use arrow keys. Double-click to reset.': ['Arrastra o usa las flechas. Doble clic para restablecer.', 'Arraste ou use as setas. Clique duplo para redefinir.', 'Glissez ou utilisez les flèches. Double-clic pour réinitialiser.'],
    'Decrease width': ['Reducir ancho', 'Diminuir largura', 'Réduire la largeur'],
    'Increase width': ['Aumentar ancho', 'Aumentar largura', 'Augmenter la largeur'],
    'Reset': ['Restablecer', 'Redefinir', 'Réinitialiser'],
    'Apply': ['Aplicar', 'Aplicar', 'Appliquer'],
    'Close': ['Cerrar', 'Fechar', 'Fermer'],
    'Keyboard shortcuts': ['Atajos de teclado', 'Atalhos de teclado', 'Raccourcis clavier'],
    'Enable single-character shortcuts': ['Activar atajos de un carácter', 'Ativar atalhos de um caractere', 'Activer les raccourcis à un caractère'],
    'Search Adminer…': ['Buscar en Adminer…', 'Pesquisar no Adminer…', 'Rechercher dans Adminer…'],
    'Toggle theme': ['Cambiar tema', 'Alternar tema', 'Changer de thème'],
    'Database': ['Base de datos', 'Banco de dados', 'Base de données'],
    'Databases': ['Bases de datos', 'Bancos de dados', 'Bases de données'],
    'All databases': ['Todas las bases', 'Todos os bancos', 'Toutes les bases'],
    'Tables': ['Tablas', 'Tabelas', 'Tables'],
    'tables': ['tablas', 'tabelas', 'tables'],
    'Size': ['Tamaño', 'Tamanho', 'Taille'],
    'Table': ['Tabla', 'Tabela', 'Table'],
    'Server': ['Servidor', 'Servidor', 'Serveur'],
    'Server details': ['Detalles del servidor', 'Detalhes do servidor', 'Détails du serveur'],
    'Filter databases…': ['Filtrar bases de datos…', 'Filtrar bancos de dados…', 'Filtrer les bases…'],
    'Filter tables…': ['Filtrar tablas…', 'Filtrar tabelas…', 'Filtrer les tables…'],
    'Filter visible rows…': ['Filtrar filas visibles…', 'Filtrar linhas visíveis…', 'Filtrer les lignes visibles…'],
    'No matches': ['Sin coincidencias', 'Nenhum resultado', 'Aucun résultat'],
    'Open': ['Abrir', 'Abrir', 'Ouvrir'],
    'More details': ['Más detalles', 'Mais detalhes', 'Plus de détails'],
    'Actions': ['Acciones', 'Ações', 'Actions'],
    'Data': ['Datos', 'Dados', 'Données'],
    'Structure': ['Estructura', 'Estrutura', 'Structure'],
    'Insert': ['Insertar', 'Inserir', 'Insérer'],
    'Edit table': ['Modificar tabla', 'Alterar tabela', 'Modifier la table'],
    'View tables': ['Ver tablas', 'Ver tabelas', 'Voir les tables'],
    'Rows': ['Filas', 'Linhas', 'Lignes'],
    'Select row': ['Seleccionar fila', 'Selecionar linha', 'Sélectionner la ligne'],
    'Select all': ['Seleccionar todo', 'Selecionar tudo', 'Tout sélectionner'],
    'Search': ['Buscar', 'Pesquisar', 'Rechercher'],
    'Search data in tables': ['Buscar datos en tablas', 'Pesquisar dados nas tabelas', 'Rechercher dans les tables'],
    'Columns and filters': ['Columnas y filtros', 'Colunas e filtros', 'Colonnes et filtres'],
    'View SQL': ['Ver SQL', 'Ver SQL', 'Voir le SQL'],
    'Query': ['Consulta', 'Consulta', 'Requête'],
    'SQL suggestions': ['Sugerencias SQL', 'Sugestões SQL', 'Suggestions SQL'],
    'Query result': ['Resultado de la consulta', 'Resultado da consulta', 'Résultat de la requête'],
    'Copy query': ['Copiar consulta', 'Copiar consulta', 'Copier la requête'],
    'Copy row': ['Copiar fila', 'Copiar linha', 'Copier la ligne'],
    'Copied': ['Copiado', 'Copiado', 'Copié'],
    'Could not copy': ['No se pudo copiar', 'Não foi possível copiar', 'Échec de la copie'],
    'Column': ['Columna', 'Coluna', 'Colonne'],
    'Value': ['Valor', 'Valor', 'Valeur'],
    'Operator': ['Operador', 'Operador', 'Opérateur'],
    'Function': ['Función', 'Função', 'Fonction'],
    'Limit': ['Límite', 'Limite', 'Limite'],
    'File': ['Archivo', 'Arquivo', 'Fichier'],
  };
  let lang;
  function t(text) {
    return translations[text]?.[lang] || text;
  }

  const paths = {
    menu: 'M3 6h18M3 12h18M3 18h18',
    close: 'm6 6 12 12M18 6 6 18',
    search: 'M18 10.5a7.5 7.5 0 1 1-15 0 7.5 7.5 0 1 1 15 0Zm-2 5.5 5 5',
    moon: 'M21 13A9 9 0 0 1 11 3 9.2 9.2 0 1 0 21 13Z',
    sun: 'M16 12a4 4 0 1 1-8 0 4 4 0 1 1 8 0ZM12 2v2m0 16v2M5 5l1 1m12 12 1 1M2 12h2m16 0h2M5 19l1-1M18 6l1-1',
    language: 'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0ZM3 12h18M12 3a15 15 0 0 1 0 18M12 3a15 15 0 0 0 0 18',
    db: 'M20 5a8 3 0 1 1-16 0 8 3 0 1 1 16 0ZM4 5v14a8 3 0 0 0 16 0V5M4 12a8 3 0 0 0 16 0',
    table: 'M3 4h18v16H3zM3 9h18M3 15h18M9 9v11',
    sql: 'm4 5 6 7-6 7m9 0h7',
    import: 'M4 14v6h16v-6M12 3v12M7 8l5-5 5 5',
    dump: 'M4 14v6h16v-6M12 3v12m-5-5 5 5 5-5',
    create: 'M12 5v14M5 12h14',
    right: 'M4 12h16m-6-6 6 6-6 6',
    left: 'M20 12H4m6 6-6-6 6-6',
    sliders: 'M3 7h5m4 0h9M3 17h9m4 0h5M12 7a2 2 0 1 1-4 0 2 2 0 1 1 4 0ZM16 17a2 2 0 1 1-4 0 2 2 0 1 1 4 0Z',
    more: 'M5 12h.2M12 12h.2M19 12h.2',
    copy: 'M8 5H4v17h16V5h-4M9 3h6v5H9z',
  };
  function el(tag, classes, text) {
    const node = document.createElement(tag);
    if (classes) node.className = classes;
    if (text != null) node.textContent = text;
    return node;
  }
  function icon(name) {
    const ns = 'http://www.w3.org/2000/svg';
    const svg = document.createElementNS(ns, 'svg');
    const path = document.createElementNS(ns, 'path');
    path.setAttribute('d', paths[name]);
    svg.setAttribute('viewBox', '0 0 24 24');
    svg.setAttribute('aria-hidden', 'true');
    svg.append(path);
    return svg;
  }
  function button(classes, label, action, symbol) {
    const node = el('button', classes);
    node.type = 'button';
    if (symbol) {
      node.append(icon(symbol));
      node.setAttribute('aria-label', t(label));
      node.title = t(label);
    } else node.textContent = t(label);
    node.addEventListener('click', action);
    return node;
  }
  function link(href, text, classes, symbol) {
    const node = el('a', classes, text);
    node.href = href;
    if (symbol) node.prepend(icon(symbol));
    return node;
  }
  function dialog(title) {
    const node = el('dialog', 'plak-dialog');
    node.setAttribute('aria-label', t(title));
    const header = el('header');
    header.append(el('h2', '', t(title)), button('plak-icon', 'Close', () => node.close(), 'close'));
    node.append(header);
    node.addEventListener('click', e => {
      if (e.target !== node) return;
      const box = node.getBoundingClientRect();
      if (e.clientX < box.left || e.clientX > box.right || e.clientY < box.top || e.clientY > box.bottom) node.close();
    });
    document.body.append(node);
    return node;
  }
  function filter(label, onInput) {
    const wrap = el('label', 'plak-filter');
    const input = el('input');
    input.type = 'search';
    input.placeholder = t(label);
    input.setAttribute('aria-label', t(label));
    input.autocomplete = 'off';
    input.spellcheck = false;
    input.addEventListener('input', () => onInput(input.value.trim().toLowerCase()));
    input.addEventListener('keydown', e => {
      if (e.key === 'Enter') e.preventDefault();
    });
    wrap.append(icon('search'), input);
    return wrap;
  }
  function copyButton(label, value) {
    const copy = button('plak-icon', label, async e => {
      // Adminer delegates clicks on cells to its bulk-selection handler.
      e.stopPropagation();
      const status = $('#plak-status');
      status.textContent = '';
      try {
        await navigator.clipboard.writeText(value());
        status.textContent = t('Copied');
      } catch { status.textContent = t('Could not copy'); }
      clearTimeout(status.timer);
      status.timer = setTimeout(() => { status.textContent = ''; }, 3000);
    }, 'copy');
    copy.addEventListener('dblclick', e => e.stopPropagation());
    return copy;
  }

  /* Local context is independent of Adminer's login, forms and navigation. */
  function localContext(brand, foot) {
    const home = new URL('/', location.href);
    if (home.hostname.startsWith('db.')) home.hostname = home.hostname.slice(3);
    else if (home.port === '9902') home.port = '9900';
    const bar = el('div', 'plak-local-context');
    bar.setAttribute('role', 'region');
    bar.setAttribute('aria-label', t('Local environment'));
    bar.append(el('span', 'ctx-local', 'LOCAL'), el('span', 'ctx-host', location.host),
      el('span', 'ctx-service', '·  MariaDB'), link(home, '← ' + t('Back to dashboard'), 'ctx-link'));
    document.body.prepend(bar);
    document.body.classList.add('plak-has-local-bar');
    brand.append(el('span', 'plak-local-pill', 'LOCAL'));
    foot.append(link(home, t('Back to dashboard'), '', 'left'));
    $('.logout')?.setAttribute('hidden', '');
    const favicon = $('link[data-plak-favicon]');
    if (favicon) {
      all('link[rel~="icon"], link[rel="apple-touch-icon"]').forEach(node => {
        if (node !== favicon) node.remove();
      });
      document.head.append(favicon);
    }
  }

  function resizeMenu(menu, foot) {
    const handle = el('div', 'plak-menu-resize');
    handle.tabIndex = 0;
    handle.title = t('Drag or use arrow keys. Double-click to reset.');
    handle.setAttribute('role', 'separator');
    handle.setAttribute('aria-label', t('Menu width'));
    handle.setAttribute('aria-controls', menu.id);
    handle.setAttribute('aria-orientation', 'vertical');
    handle.setAttribute('aria-valuemin', MIN_W);
    handle.setAttribute('aria-valuemax', MAX_W);
    menu.after(handle);

    const width = () => parseInt(getComputedStyle(html).getPropertyValue('--menu-width'), 10);
    const sync = () => handle.setAttribute('aria-valuenow', width());
    function apply(value, persist = true) {
      if (value === null) html.style.removeProperty('--menu-width');
      else {
        if (!Number.isFinite(value)) return;
        value = Math.max(MIN_W, Math.min(MAX_W, Math.round(value)));
        html.style.setProperty('--menu-width', value + 'px');
      }
      sync();
      if (persist) save(KEY_WIDTH, value);
    }
    sync();
    matchMedia('(max-width: 1180px)').addEventListener('change', sync);
    handle.addEventListener('keydown', e => {
      const step = e.shiftKey ? 1 : 10;
      const keys = { ArrowLeft: width() - step, ArrowRight: width() + step, Home: MIN_W, End: MAX_W, Enter: null };
      if (!Object.hasOwn(keys, e.key)) return;
      e.preventDefault();
      apply(keys[e.key]);
    });
    handle.addEventListener('dblclick', () => apply(null));
    let initial;
    handle.addEventListener('pointerdown', e => {
      if (!e.isPrimary || e.button !== 0) return;
      initial = html.style.getPropertyValue('--menu-width');
      handle.setPointerCapture(e.pointerId);
      document.body.classList.add('plak-menu-resizing');
    });
    handle.addEventListener('pointermove', e => {
      if (handle.hasPointerCapture(e.pointerId)) apply(e.clientX, false);
    });
    handle.addEventListener('pointerup', e => {
      if (handle.hasPointerCapture(e.pointerId)) apply(width());
    });
    handle.addEventListener('pointercancel', () => apply(initial ? parseInt(initial, 10) : null, false));
    handle.addEventListener('lostpointercapture', () => document.body.classList.remove('plak-menu-resizing'));

    const sheet = dialog('Menu width');
    const form = el('form');
    form.method = 'dialog';
    const label = el('label', '', t('Width in pixels (180–480)'));
    const input = el('input');
    input.type = 'number';
    input.required = true;
    input.min = MIN_W;
    input.max = MAX_W;
    input.id = 'plak-width';
    label.htmlFor = input.id;
    const controls = el('div', 'plak-width-controls');
    const change = delta => {
      const current = Number.isFinite(input.valueAsNumber) ? input.valueAsNumber : width();
      input.value = Math.min(MAX_W, Math.max(MIN_W, current + delta));
    };
    const less = button('plak-btn', '−', () => change(-1));
    const more = button('plak-btn', '+', () => change(1));
    less.setAttribute('aria-label', t('Decrease width'));
    more.setAttribute('aria-label', t('Increase width'));
    controls.append(less, input, more);
    const actions = el('footer');
    actions.append(button('plak-btn', 'Reset', () => { apply(null); sheet.close(); }),
      el('button', 'plak-btn plak-primary', t('Apply')));
    form.append(label, controls, actions);
    form.addEventListener('submit', e => {
      e.preventDefault();
      // Adminer 6 rewrites every bubbling GET submission into a navigation.
      e.stopPropagation();
      apply(input.valueAsNumber);
      sheet.close();
    });
    sheet.append(form);
    const opener = button('plak-menu-width', 'Menu width', () => {
      input.value = width();
      sheet.showModal();
      input.focus();
      input.select();
    });
    opener.prepend(icon('sliders'));
    foot.prepend(opener);
  }

  function drawer(menu, nav) {
    const overlay = el('div', 'plak-overlay');
    const toggle = button('plak-icon plak-menu-toggle', 'Open navigation', () => setOpen(true), 'menu');
    toggle.setAttribute('aria-controls', menu.id);
    toggle.setAttribute('aria-expanded', 'false');
    nav.prepend(toggle);
    const close = button('plak-icon plak-menu-close', 'Close navigation', () => setOpen(false), 'close');
    $('.plak-brand', menu).after(close);
    menu.before(overlay);
    let open = false;
    const outside = all('.plak-skip,.plak-topbar,.plak-local-context,#content,#foot,.plak-menu-resize');
    function setOpen(value) {
      open = value;
      menu.classList.toggle('plak-open', open);
      menu.setAttribute('role', open ? 'dialog' : 'navigation');
      if (open) menu.setAttribute('aria-modal', 'true');
      else menu.removeAttribute('aria-modal');
      toggle.setAttribute('aria-expanded', open);
      outside.forEach(node => { node.inert = open; });
      if (open) menu.scrollTop = 0;
      (open || !mobile.matches ? $('.plak-brand', menu) : toggle).focus({ preventScroll: true });
    }
    overlay.addEventListener('click', () => setOpen(false));
    mobile.addEventListener('change', () => {
      if (open) setOpen(false);
      else if (mobile.matches && menu.contains(document.activeElement)) toggle.focus();
    });
    // A click on the drawer background can move focus to the document.
    // Escape must still dismiss the drawer and restore the trigger.
    document.addEventListener('keydown', e => {
      if (!open || e.defaultPrevented) return;
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        setOpen(false);
      } else if (e.key === 'Tab') {
        const targets = all('a[href],button:enabled,input:enabled,select:enabled', menu).filter(n => n.tabIndex >= 0 && n.offsetWidth);
        const first = targets[0], last = targets[targets.length - 1];
        if (!menu.contains(e.target) || e.target === (e.shiftKey ? first : last)) {
          e.preventDefault();
          (e.shiftKey ? last : first).focus();
        }
      }
    }, true);
  }

  // Adminer 6 returns several commands per suggestion. Model the native
  // up/down and left/right navigation as a grid, not links nested in options.
  function jumpGrid(jump, input) {
    input.setAttribute('aria-haspopup', 'grid');
    // The core creates the popup lazily, on the first non-empty search.
    input.removeAttribute('aria-controls');
    new MutationObserver(() => {
      const list = $('#jump-list', jump);
      if (!list) return;
      input.setAttribute('aria-controls', list.id);
      list.setAttribute('role', 'grid');
      list.setAttribute('aria-label', t('Search Adminer…'));
      for (const row of all('li[role=option]', list)) {
        row.setAttribute('role', 'row');
        const name = $('a', row)?.textContent;
        Array.from(row.children).forEach((item, index) => {
          const cell = el('span');
          cell.id = row.id + '-cell-' + index;
          cell.setAttribute('role', 'gridcell');
          if (item.matches('a')) item.tabIndex = -1;
          if (index) cell.setAttribute('aria-label', name + ' · ' + item.textContent);
          item.replaceWith(cell);
          cell.append(item);
        });
      }
      const cell = $('.current', list)?.closest('[role=gridcell]');
      if (cell && input.getAttribute('aria-expanded') === 'true') {
        input.setAttribute('aria-activedescendant', cell.id);
      } else input.removeAttribute('aria-activedescendant');
    }).observe(jump, { subtree: true, childList: true, attributes: true, attributeFilter: ['class', 'aria-expanded'] });
  }

  function topActions(actions, menu, server) {
    const toggle = button('plak-icon plak-theme-toggle', 'Toggle theme', () => {
      html.dataset.theme = html.dataset.theme === 'dark' ? 'light' : 'dark';
      save(KEY_THEME, html.dataset.theme);
      renderToggle();
    });
    function renderToggle() {
      const dark = html.dataset.theme === 'dark';
      toggle.replaceChildren(icon(dark ? 'sun' : 'moon'));
      toggle.title = t(dark ? 'Switch to light theme' : 'Switch to dark theme');
      toggle.setAttribute('aria-label', toggle.title);
    }
    renderToggle();

    const search = dialog('Search Adminer…');
    const jump = $('#jump');
    const list = el('div', 'plak-results');
    // 6.x owns the jump list, SQL actions, completion and key bindings. In
    // 5.x filter links from the actual session instead of guessing routes.
    const fallback = () => {
      const entries = all('.links a, #tables a.select', menu).map(a => ({
        href: a.href, name: a.matches('.select') ? a.parentElement.dataset.tableName : a.textContent,
      }));
      const db = $('[name=db]', menu);
      if (db && server) for (const option of db.options) {
        if (!option.value || option.disabled) continue;
        const url = new URL(server);
        url.searchParams.set('db', option.value);
        entries.push({ href: url.href, name: option.text });
      }
      const nodes = entries.filter(item => item.name).map(item => link(item.href, item.name));
      const fill = query => {
        list.replaceChildren(...nodes.filter(a => a.textContent.toLowerCase().includes(query)));
        if (!list.children.length) list.append(el('p', '', t('No matches')));
      };
      fill('');
      return filter('Search Adminer…', fill);
    };
    const field = jump || fallback();
    const input = $('input[type=search]', field);
    input.placeholder = t('Search Adminer…');
    input.setAttribute('aria-label', input.placeholder);
    search.append(field, list);
    search.addEventListener('keydown', e => {
      if (e.key !== 'Escape') return;
      e.preventDefault();
      e.stopPropagation();
      search.close();
    }, true);
    if (jump) jumpGrid(jump, input);
    else input.addEventListener('keydown', e => {
      const first = $('a', list);
      if (e.key === 'Enter') first?.click();
      if (e.key === 'ArrowDown') { e.preventDefault(); first?.focus(); }
    });
    const openSearch = () => {
      search.showModal();
      input.focus();
      input.select();
    };
    const finder = button('plak-search', 'Search Adminer…', openSearch);
    finder.replaceChildren(icon('search'), el('span', '', t('Search Adminer…')), el('kbd', '', '⌘ K'));
    finder.setAttribute('aria-keyshortcuts', 'Control+k Meta+k');
    if (server) actions.append(finder);

    const help = dialog('Keyboard shortcuts');
    const label = el('label', 'plak-shortcuts');
    const enabled = el('input');
    enabled.type = 'checkbox';
    enabled.checked = read(KEY_SHORTCUTS) !== 'off';
    enabled.addEventListener('change', () => save(KEY_SHORTCUTS, enabled.checked ? 'on' : 'off'));
    label.append(enabled, t('Enable single-character shortcuts'));
    help.append(label);
    for (const [name, keys] of [['Search Adminer…', 'Ctrl+K · ⌘K · /'], ['Toggle theme', 'T'], ['Keyboard shortcuts', '?'], ['Close', 'Esc']]) {
      if (!server && name === 'Search Adminer…') continue;
      const row = el('div', 'plak-shortcut', t(name));
      row.append(el('kbd', '', keys));
      help.append(row);
    }
    const helpButton = button('plak-icon plak-help', '?', () => help.showModal());
    helpButton.title = t('Keyboard shortcuts');
    helpButton.setAttribute('aria-label', helpButton.title);
    helpButton.replaceChildren(el('span', '', '?'));
    helpButton.firstChild.setAttribute('aria-hidden', 'true');
    actions.append(helpButton, toggle);

    const langForm = $('#lang')?.closest('form');
    if (langForm) {
      langForm.classList.add('plak-language');
      langForm.prepend(icon('language'), el('span', '', html.lang.split('-')[0].toUpperCase()));
      actions.append(langForm);
    }
    window.addEventListener('keydown', e => {
      if (e.defaultPrevented || e.isComposing || e.altKey) return;
      const key = e.key.toLowerCase();
      const modified = e.ctrlKey || e.metaKey;
      const shortcut = server && key === 'k' && modified && !e.shiftKey;
      if (e.key === 'Tab' && e.target.matches('pre.sqlarea[contenteditable]')) {
        // JUSH uses Tab for indentation. Let the browser move focus instead.
        e.stopImmediatePropagation();
        return;
      }
      if (menu.classList.contains('plak-open') || $('dialog[open]')) {
        if (shortcut) { e.preventDefault(); e.stopImmediatePropagation(); }
        return;
      }
      if (!shortcut && (modified || !enabled.checked || e.target.isContentEditable ||
        e.target.matches('input,select,textarea'))) return;
      const action = shortcut || (server && key === '/') ? openSearch :
        key === '?' ? () => help.showModal() : key === 't' ? () => toggle.click() : null;
      if (action) {
        e.preventDefault();
        e.stopImmediatePropagation();
        if (!e.repeat) action();
      }
    }, true);
  }

  // A filter must never leave selected rows hidden from a bulk operation.
  function rowFilter(table, label, matches) {
    const rows = all('tbody > tr:not(.plak-totals)', table);
    const totals = $('.plak-totals', table);
    const status = el('span', 'plak-count');
    status.setAttribute('role', 'status');
    const master = $('thead input[type=checkbox]', table);
    const field = filter(label, query => {
      let count = 0;
      rows.forEach(row => {
        row.hidden = !!query && !matches(row).toLowerCase().includes(query) && !$('input:checked', row);
        if (!row.hidden) count++;
      });
      if (master) master.disabled = !!query;
      if (totals) totals.hidden = !!query;
      status.textContent = query ? (count ? count + ' / ' + rows.length : t('No matches')) : '';
    });
    field.append(status);
    return field;
  }

  // Keep the native panels in their original forms: the toolbar only controls
  // their visibility. Links in a column header can also reveal the filters.
  function panelButton(toolbar, node, label, symbol, open = false) {
    if (!node) return;
    if (!node.id) node.id = 'plak-panel-' + toolbar.children.length;
    const trigger = button(symbol ? 'plak-icon' : 'plak-btn', label, () => setOpen(node.hidden), symbol);
    trigger.setAttribute('aria-controls', node.id);
    function setOpen(value) {
      trigger.setAttribute('aria-expanded', value);
      node.hidden = !value;
    }
    setOpen(open);
    toolbar.append(trigger);
    return setOpen;
  }

  function directory(table, db, toolbar) {
    const tables = !!db;
    table.classList.add('plak-index');
    const titles = table.tHead?.rows[0];
    if (!titles) return;
    // 5.x has plain headings, 6.x has sortable links. The IDs in the first
    // object row carry the same field names in both, regardless of locale.
    const sample = $('a[id^="Table-"], a[id^="Db-"]', table)?.closest('tr');
    if (!sample) return;
    const fields = Array.from(sample.cells, cell => {
      const id = cell.id || $('[id]', cell)?.id || '';
      return id.split('-')[0];
    });
    const compact = ['Table', 'Engine', 'Rows', 'Data_length'];
    const extra = [];
    fields.forEach((key, index) => {
      if (!tables || index < 2) return;
      if (!compact.includes(key)) extra.push(index);
      const cell = titles.cells[index];
      if (!cell) return;
      if (key === 'Data_length' || key === 'Rows') {
        const title = $('a[href*="order="]', cell) || cell;
        if (title.firstChild?.nodeType === Node.TEXT_NODE) {
          title.firstChild.textContent = t(key === 'Rows' ? 'Rows' : 'Size') + ' ';
        }
      }
    });
    const head = el('th', 'plak-actions');
    head.append(el('span', 'plak-sr', t('Actions')));
    titles.append(head);
    for (const cell of titles.cells) {
      if (cell.tagName === 'TH') cell.scope = 'col';
      else if (cell.cellIndex > 0) cell.setAttribute('role', 'columnheader');
    }
    for (const row of table.rows) {
      for (const index of extra) row.cells[index]?.classList.add('plak-extra');
      if (row === titles) continue;
      const rowHeader = $('th', row);
      if (rowHeader) rowHeader.scope = 'row';
      const name = $('a[id^="Table-"], a[id^="Db-"]', row);
      const data = $('a[id^="Rows-"]', row);
      if (!name) {
        row.classList.add('plak-totals');
        if (row.cells.length < titles.cells.length) {
          const rest = el('td');
          rest.colSpan = titles.cells.length - row.cells.length;
          row.append(rest);
        }
        continue;
      }
      row.classList.add('plak-item');
      row.cells[2]?.classList.add('plak-engine');
      const size = tables ? row.cells[fields.indexOf('Data_length')] : row.cells[4];
      size?.classList.add('plak-size');
      const count = tables ? data?.parentElement : row.cells[3];
      if (count) {
        count.classList.add('plak-rows');
        count.dataset.label = t(tables ? 'Rows' : 'Tables');
      }
      name.classList.add('plak-object');
      name.prepend(icon(tables ? 'table' : 'db'));
      const actions = el('td', 'plak-actions');
      if (tables && data) actions.append(link(name.href, t('Structure')));
      const open = link(data?.href || name.href, t(data ? 'Data' : 'Open'), 'plak-btn');
      open.append(icon('right'));
      open.setAttribute('aria-label', open.textContent + ' · ' + name.textContent);
      actions.append(open);
      row.append(actions);
    }
    if (extra.length) {
      const more = button('plak-btn', 'More details', () => {
        more.setAttribute('aria-pressed', table.classList.toggle('plak-wide'));
      });
      more.setAttribute('aria-pressed', 'false');
      more.prepend(icon('sliders'));
      toolbar.append(more);
    }
    toolbar.prepend(rowFilter(table, tables ? 'Filter tables…' : 'Filter databases…',
      row => $('.plak-object', row)?.textContent || row.textContent));
  }

  function recordActions(table) {
    const rows = Array.from(table.tBodies[0]?.rows || []);
    const header = table.tHead?.rows[0];
    if (!header || !rows.length || !rows.every(row => $('input[name="check[]"]', row.cells[0]))) return;
    // Leave native checkbox and data indices intact: Adminer uses them for
    // selection and inline editing. Only the existing edit link moves.
    table.classList.add('plak-records');
    const head = el('th', 'plak-record-actions');
    head.append($('a', header.cells[0]) || el('span', 'plak-sr', t('Actions')));
    header.append(head);
    for (const row of rows) {
      const actions = el('td', 'plak-record-actions');
      const edit = $('a.edit', row.cells[0]);
      const index = row.sectionRowIndex + 1;
      if (edit) {
        edit.setAttribute('aria-label', edit.textContent.trim() + ' · ' + index);
        actions.append(edit);
      }
      const copy = copyButton('Copy row', () => Array.from(row.cells).slice(1, -1).map(td => td.innerText).join('\t'));
      copy.setAttribute('aria-label', t('Copy row') + ' ' + index);
      actions.append(copy);
      row.append(actions);
    }
  }

  function enhanceContent(content, menu, db, params, dbHome) {
    const heading = $('h2', content);
    if (!heading) return;
    const dbTable = !db && $('a[id^="Db-"]', content)?.closest('table');
    const tables = $('#tables-views');
    const index = dbTable || $('a[id^="Table-"]', content)?.closest('table');
    const data = $('#table', content);
    const menuLinks = $('#menu .links');
    const links = $(':scope > p.links', content);
    const native = key => $(`a[href*="${key}="]`, menuLinks || menu);
    const head = el('div', 'plak-head');
    const title = el('div');
    const actions = el('div', 'plak-actions');
    const toolbar = el('div', 'plak-toolbar');
    heading.before(head);
    head.append(title, actions);
    heading.setAttribute('role', 'heading');
    heading.setAttribute('aria-level', '1');
    heading.tabIndex = -1;
    title.append(heading);
    const rowTitle = params.get('select') || params.get('table');
    const server = $('#breadcrumb a')?.textContent;
    if (dbTable) {
      heading.textContent = t('Databases');
      const info = all(':scope > p:not(.links):not(#breadcrumb)', content);
      if (info.length) {
        const more = el('details', 'plak-details');
        more.append(el('summary', '', t('Server details')), ...info);
        content.append(more);
      }
      if (links) {
        const create = $('a[href*="database="]', links);
        if (create) {
          create.className = 'plak-btn plak-primary';
          create.append(icon('right'));
          actions.append(create);
        }
        if (links.children.length) {
          const label = el('div', 'plak-label', t('Server'));
          links.classList.add('plak-server-links');
          all('a', links).forEach(a => a.prepend(icon('sliders')));
          menuLinks?.after(label, links);
        }
      }
    } else if (tables && db) {
      heading.textContent = db;
      const fieldset = tables.nextElementSibling?.querySelector('fieldset');
      if (index) panelButton(toolbar, fieldset, 'Search data in tables', 'search', params.has('query'));
      tables.classList.add('plak-sr');
    } else if (rowTitle && links) {
      heading.textContent = rowTitle;
    }
    const description = [server, db && !tables ? db : '', tables ? all('#tables li', menu).length + ' ' + t('tables') : ''].filter(Boolean);
    if (description.length) title.append(el('p', 'plak-meta', description.join(' · ')));
    function action(parent, key, style) {
      const source = native(key);
      if (source) parent.append(link(source.href, source.textContent, 'plak-btn ' + style, key));
    }
    if (tables || rowTitle) action(actions, 'sql', 'plak-soft');
    if (tables) action(actions, 'create', '');
    if (rowTitle) action(actions, 'dump', '');
    if (index) {
      action(toolbar, 'import', '');
      action(toolbar, 'dump', '');
      directory(index, db, toolbar);
      if (tables) panelButton(toolbar, links, 'Actions', 'more');
      head.after(toolbar);
    }
    if (links && (rowTitle || params.has('edit') || params.get('create'))) {
      links.classList.add('plak-tabbar');
      links.setAttribute('role', 'navigation');
      links.setAttribute('aria-label', t('Table'));
      const names = { select: 'Data', table: 'Structure', edit: 'Insert', create: 'Edit table' };
      for (const a of all('a', links)) {
        const route = new URL(a.href).searchParams;
        const key = Object.keys(names).find(k => route.has(k));
        if (key && !route.has('where') && !route.has('copy')) a.textContent = t(names[key]);
        if (a.classList.contains('active')) a.setAttribute('aria-current', 'page');
      }
      const insert = $('a[href*="edit="]', links);
      const alter = $('a[href*="create="]', links);
      if (insert && alter) alter.before(insert);
    }
    if (params.has('select')) {
      const form = $('#form');
      const sql = $('p > code.sql, p > code.jush-sql', content)?.parentElement;
      if (form && $('#fieldset-search', form)) {
        const configured = [...params.keys()].some(k => /^(columns|where|order|limit|text_length)/.test(k));
        form.before(toolbar);
        panelButton(toolbar, sql, 'View SQL');
        const showFilters = panelButton(toolbar, form, 'Columns and filters', null, configured);
        all('th a[href="#fieldset-search"]', content).forEach(a => {
          a.addEventListener('click', () => showFilters(true), true);
        });
      }
      if (data && !params.has('modify')) {
        toolbar.prepend(rowFilter(data, 'Filter visible rows…', row => row.textContent));
        recordActions(data);
      }
    }
    const query = $('textarea.sqlarea[name=query]', content);
    if (query) {
      const form = query.form;
      form.classList.add('plak-query');
      if (db && dbHome) actions.append(link(dbHome, t('View tables'), 'plak-btn', 'table'));
      const bar = el('div', 'plak-query-title');
      bar.append(el('h3', '', t('Query')), copyButton('Copy query', () => $('pre.sqlarea', form)?.innerText ?? query.value));
      form.prepend(bar);
      const result = $('.scrollable', content);
      if (result && !form.contains(result)) {
        if (form.parentElement === content) head.after(form);
        result.before(el('h3', '', t('Query result')));
      }
    }
  }

  function labelControls(root) {
    for (const input of all('input:not([type=hidden]),select,textarea,pre.sqlarea[contenteditable]', root)) {
      if (input.matches('[type=submit],[type=button],[type=reset],[aria-label],[aria-labelledby]') ||
          Array.from(input.labels || []).some(label => label.textContent.trim())) continue;
      if (input.matches('pre.sqlarea')) {
        input.setAttribute('role', 'textbox');
        input.setAttribute('aria-multiline', 'true');
      }
      const cell = input.closest('td,th');
      const row = cell?.parentElement;
      const table = cell?.closest('table');
      const header = table?.tHead?.rows[0]?.cells[cell.cellIndex];
      const column = header && header !== cell ? header.textContent.trim() : '';
      const name = input.name || '';
      const title = $('th', row || input)?.textContent.trim() || '';
      const legend = input.closest('fieldset')?.querySelector('legend')?.textContent.trim();
      const part = name.match(/\[(col|val|op|fun)\]$/)?.[1] || name;
      const extra = { col: 'Column', val: 'Value', op: 'Operator', fun: 'Function', limit: 'Limit', query: 'Search' }[part];
      let label;
      if (input.matches('.jush-autocomplete')) label = t('SQL suggestions');
      else if (input.matches('.sqlarea')) label = t('Query') + ' SQL';
      else if (input.matches('thead input[type=checkbox]')) label = input.title || t('Select all');
      else if (row && input.type === 'checkbox' && /\[\]$/.test(name)) {
        label = [t('Select row'), title || row.sectionRowIndex + 1, column].filter(Boolean).join(' · ');
      } else {
        label = [title, column, legend, extra && t(extra)].filter(Boolean).join(' · ');
        if (!label) label = input.title || input.placeholder || (input.type === 'file' ? t('File') : name);
      }
      if (label) input.setAttribute('aria-label', label);
    }
  }

  function init() {
    const menu = $('#menu'), content = $('#content');
    if (!content || !menu || $('.plak-topbar')) return;
    const cookie = document.cookie.match(/(?:^|;\s*)plak_lang=(en|es|pt|fr)\b/);
    const code = (html.lang || cookie?.[1] || 'en').toLowerCase().split('-')[0];
    lang = ['es', 'pt', 'fr'].indexOf(code);
    const sql = $('.links a[href*="sql="]', menu);
    const db = $('#dbs [name=db]')?.value || '';
    const current = new URLSearchParams(location.search);
    // The SQL link carries the driver, server, namespace and user for this
    // session. Keep those parameters instead of hard-coding an empty login.
    const base = sql ? new URL(sql.href) : null;
    base?.searchParams.delete('sql');
    const dbHome = base?.href;
    base?.searchParams.delete('db');
    base?.searchParams.delete('ns');
    const serverHome = base?.href;
    const heading = $('h2', content);
    const skip = link('#content', t('Skip to content'), 'plak-skip');
    content.setAttribute('role', 'main');
    content.tabIndex = -1;
    skip.addEventListener('click', e => {
      e.preventDefault();
      (heading || content).focus();
      window.scrollTo(0, 0);
    });
    document.body.classList.add('plak-ui');
    const top = el('header', 'plak-topbar');
    const nav = el('nav', 'plak-crumbs');
    nav.setAttribute('aria-label', t('Breadcrumb'));
    const actions = el('div', 'plak-top-actions');
    top.append(nav, actions);
    content.before(menu, top);
    menu.setAttribute('role', 'navigation');
    menu.setAttribute('aria-label', t('Adminer navigation'));
    const brand = link(serverHome || './', '', 'plak-brand');
    brand.id = 'h1';
    const name = el('span', 'plak-brand-name', 'Plak');
    name.append(el('b', '', '.'));
    brand.append(el('span', 'plak-mark'), name, el('span', 'plak-db', 'DB'));
    // Adminer updates #version asynchronously, including on the login page.
    const version = $('.version', menu);
    if (version) {
      version.hidden = true;
      menu.append(version);
    }
    $('h1', menu)?.replaceWith(brand);
    const foot = el('div', 'plak-menu-foot');
    menu.append(foot);
    localContext(brand, foot);
    document.body.prepend(skip);
    const status = el('div');
    status.id = 'plak-status';
    status.setAttribute('role', 'status');
    document.body.append(status);

    const links = $('.links', menu);
    if (links) {
      const dbLabel = $('#dbs label');
      if (dbLabel) {
        const select = $('select', dbLabel);
        if (select) {
          if (!select.options[0]?.text) select.options[0].text = t('All databases');
          dbLabel.replaceChildren(t('Database'), select);
        }
      }
      for (const a of all('a', links)) {
        const url = new URL(a.href);
        const key = ['sql', 'import', 'dump', 'create'].find(k => url.searchParams.has(k));
        if (key) a.prepend(icon(key));
      }
      if (db && dbHome) links.prepend(link(dbHome, t('Tables'), '', 'table'));
      if (serverHome) links.prepend(link(serverHome, t('Databases'), '', 'db'));
      for (const a of all('a', links)) {
        if (a.classList.contains('active') || a.href === location.href ||
            (a.href === dbHome && db && $('#tables-views')) || (a.href === serverHome && $('a[id^="Db-"]', content))) {
          a.setAttribute('aria-current', 'page');
        }
      }
    }
    const tree = $('#tables', menu);
    if (tree) {
      const items = all('li', tree);
      const empty = el('p', 'plak-empty', t('No matches'));
      empty.hidden = true;
      empty.setAttribute('role', 'status');
      const search = filter('Filter tables…', value => {
        for (const item of items) item.hidden = !item.dataset.tableName.toLowerCase().includes(value);
        empty.hidden = items.some(item => !item.hidden);
      });
      for (const item of items) {
        const structure = $('.structure, a.view, span', item);
        const table = (structure || item).textContent.trim();
        item.dataset.tableName = table;
        const select = $('a.select', item);
        if (select && structure) {
          structure.after(select);
          select.textContent = t('Data');
          select.setAttribute('aria-label', t('Data') + ' · ' + table);
        }
        $('a.active', item)?.setAttribute('aria-current', 'page');
      }
      tree.before(el('div', 'plak-label', t('Tables')));
      if (!$('#tables-views')) tree.before(search, empty);
    }
    enhanceContent(content, menu, db, current, dbHome);
    const table = current.get('select') || current.get('table');
    const home = !!$('a[id^="Db-"]', content);
    if (serverHome && !home) nav.append(link(serverHome, t('Databases')));
    if (db && dbHome && !$('#tables-views')) nav.append(link(dbHome, db, 'plak-current-db'));
    nav.append(el('b', '', table || heading?.textContent || 'Adminer'));
    topActions(actions, menu, serverHome);
    resizeMenu(menu, foot);
    drawer(menu, nav);

    for (const table of all('table', content)) {
      if (table.parentElement.closest('table')) continue;
      let region = table.parentElement;
      if (!region.classList.contains('scrollable')) {
        region = el('div', 'scrollable');
        table.before(region);
        region.append(table);
      }
      region.tabIndex = 0;
      region.setAttribute('role', 'region');
      region.setAttribute('aria-label', heading?.textContent || t('Rows'));
      if (!table.classList.contains('plak-index')) table.classList.add('plak-grid');
    }
    labelControls(content);
    // JUSH creates a contenteditable pre and replaces the suggestions select
    // as the user types. Wait for those controls, not for every text mutation.
    const query = $('textarea.sqlarea', content);
    if (query) new MutationObserver(records => {
      if (records.some(r => [...r.addedNodes].some(n => n.matches?.('.sqlarea,.jush-autocomplete')))) {
        labelControls(query.parentElement);
      }
    }).observe(query.parentElement, { childList: true });
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
  else init();
})();

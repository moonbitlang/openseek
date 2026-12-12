// Installed by the Android shell at document start on the trusted console origin.
// The shared MoonBit/Rabbita page owns history, streaming, approvals and routing;
// this bridge mirrors mounted navigation, workspaces, settings and skills state to Compose.
(() => {
    const ORIGIN = 'https://moonbit365.com';
    const CHANNEL_NAME = 'openseekAndroidNav';

    function isConsole() {
        return location.origin === ORIGIN &&
            (/^\/(cloud(?:\/|$)|device\/)/.test(location.pathname) ||
                location.pathname.startsWith('/console/android/'));
    }
    if (!isConsole()) return;

    const owns = domain => window.consoleMobileShellV2?.capabilities.includes(domain) === true;

    function post(payload) {
        const channel = window[CHANNEL_NAME];
        if (!channel || typeof channel.postMessage !== 'function') return;
        try {
            channel.postMessage(JSON.stringify(payload));
        } catch (_) {
            // Ignore transient channel errors during document teardown.
        }
    }

    function colorChannels(cssColor) {
        if (!cssColor) return null;
        const rgb = cssColor.match(/^rgb\((\d+),\s*(\d+),\s*(\d+)\)$/);
        return rgb ? rgb.slice(1, 4).map(Number) : null;
    }

    function installOutgoingPreview(signal) {
        const sendLabels = ['Send', '发送', '傳送', 'Enviar', '送信'];
        function lastUser(stream) {
            const rows = stream.querySelectorAll(':scope > .msg.user');
            return rows.item(rows.length - 1);
        }
        let pending = null;
        const observer = new MutationObserver(update);

        function clear() {
            observer.disconnect();
            if (!pending) return;
            clearTimeout(pending.unlockCheck);
            pending.stream.removeAttribute('data-android-outgoing');
            pending.card.removeAttribute('data-android-sending');
            pending = null;
        }

        function update() {
            if (!pending) return;
            const transcript = document.querySelector('main > #transcript[data-transcript-session]');
            const stream = transcript?.querySelector('#stream');
            const card = document.querySelector('main > .composer .composer-inner');
            const editor = card?.querySelector('#task');
            if (!stream || !editor) return clear();
            const session = transcript.dataset.transcriptSession;
            const send = card.querySelector('#send');
            if (session !== pending.session) {
                if (!pending.session.startsWith('draft:') || location.pathname !== '/cloud/session/' + session ||
                    editor.value !== pending.text || !send?.disabled) return clear();
                pending.session = session;
            }
            const last = lastUser(stream);
            if (last && (last.id || last) !== pending.previous) {
                if (pending.stream.hasAttribute('data-android-outgoing')) {
                    last.setAttribute('data-android-admitted', '');
                }
                return clear();
            }
            if (card.querySelector('#stop') && !editor.value) pending.admitted = true;
            if (send?.disabled || pending.admitted) pending.locked = true;
            else if (pending.locked || !send || editor.value !== pending.text) return clear();
            if (document.querySelector('main .notice.error')) return clear();
            if (pending.stream !== stream) pending.stream.removeAttribute('data-android-outgoing');
            if (pending.card !== card) pending.card.removeAttribute('data-android-sending');
            pending.stream = stream;
            pending.card = card;
            if (!stream.hasAttribute('data-android-outgoing')) {
                stream.dataset.androidOutgoing = pending.label;
                if (document.activeElement === editor) editor.blur();
                transcript.scrollTop = transcript.scrollHeight;
            }
            card.toggleAttribute('data-android-sending', !pending.admitted && editor.value === pending.text);
        }

        function submitted(card, event) {
            if (owns('transcript')) return;
            if (!card || card.querySelector('#stop, .shell-mode, .completion-menu')) return;
            const send = card.querySelector('#send:enabled');
            const editor = card.querySelector('#task:enabled');
            const transcript = document.querySelector('main > #transcript[data-transcript-session]');
            const stream = transcript?.querySelector('#stream');
            if (!editor || !stream || !sendLabels.includes(send?.title) || /^\s*\/feedback(?:\s|$)/i.test(editor.value)) return;
            const files = Array.from(card.querySelectorAll('.mention-label, .composer-image img'),
                node => node.alt || node.textContent.trim()).filter(Boolean);
            const label = [...files, editor.value].filter(Boolean).join('\n');
            if (!label.trim()) return;
            if (pending && pending.session === transcript.dataset.transcriptSession && pending.label === label) {
                event.preventDefault();
                event.stopImmediatePropagation();
                return;
            }
            clear();
            const last = lastUser(stream);
            pending = {
                stream,
                card,
                session: transcript.dataset.transcriptSession,
                previous: last?.id || last,
                text: editor.value,
                label,
                locked: false,
                admitted: false,
            };
            pending.unlockCheck = setTimeout(() => { if (!pending?.locked) clear(); }, 1000);
            const app = document.getElementById('app');
            if (app) {
                observer.observe(app, {
                    subtree: true,
                    childList: true,
                    attributes: true,
                    attributeFilter: ['disabled', 'data-transcript-session'],
                });
            }
            requestAnimationFrame(update);
        }

        document.addEventListener('click', event => {
            if (event.target?.closest?.('aside button, aside a')) clear();
            const send = event.target?.closest?.('.composer-actions #send:enabled');
            if (send) submitted(send.closest('.composer-inner'), event);
        }, {capture: true, signal});
        document.addEventListener('keydown', event => {
            if (event.key === 'Enter' && !event.shiftKey && !event.isComposing && event.keyCode !== 229 &&
                event.target?.matches?.('.composer-inner #task')) {
                submitted(event.target.closest('.composer-inner'), event);
            }
        }, {capture: true, signal});
        window.addEventListener('popstate', clear, {signal});
        window.addEventListener('pagehide', clear, {signal});
        signal.addEventListener('abort', clear, {once: true});
    }

    function boot() {
        if (!isConsole()) return;

        const projected = ['page', 'sidebar', 'workspaces', 'skills', 'chatHeader', 'settingsNavigation', 'presentation'];
        const retired = () => projected.every(owns);
        if (retired() && owns('transcript') && owns('appearance')) return;

        const compatibility = new AbortController();
        const preview = new AbortController();
        const observers = [];
        function useNegotiatedSurfaces() {
            if (owns('transcript')) preview.abort();
            if (!retired()) return;
            if (!compatibility.signal.aborted) {
                compatibility.abort();
                for (const observer of observers) observer.disconnect();
                for (const name of ['NavAction', 'SettingsOverview', 'SettingsAction', 'SkillsAction', 'RefreshWorkspaces']) {
                    delete window['__openseek' + name];
                }
            }
            if (owns('appearance')) {
                if (owns('transcript')) negotiation.disconnect();
                return;
            }
            const root = document.documentElement;
            post({event: 'update', data: null, menu: null, commands: [], theme: root.dataset.theme ?? '',
                canvas: colorChannels(getComputedStyle(root).backgroundColor) ?? colorChannels(getComputedStyle(document.body).backgroundColor)});
        }
        const negotiation = new MutationObserver(useNegotiatedSurfaces);
        negotiation.observe(document.documentElement, {
            attributes: true, attributeFilter: ['data-seekmoon-mobile-shell', 'data-theme'],
        });
        useNegotiatedSurfaces();
        if (!owns('transcript')) installOutgoingPreview(preview.signal);
        if (retired()) return;

        const cloudGroup = 'aside .sidebar-group-content[id^="section:cloud.chats:"]';
        const workGroup = 'aside .sidebar-group-content[id^="section:openseek.projects:"]';
        const toggleSelector = '.app.sidebar-collapsed button.sidebar-toggle';
        const chinese = navigator.language.startsWith('zh');
        const navLabel = chinese ? '导航' : 'Navigation';

        let bypass = false;
        let lastGroup;
        let lastCatalog;
        let lastPlacement;
        let lastGate;
        let loadState;
        let hadChat = false;
        let hadEditor = false;
        let compactContent = null;
        let nativeAnchor = null;
        let lastPanel;

        // Track live elements for Settings and Skills actions so stale IDs cannot fire.
        const identities = new WeakMap();
        const pageID = (typeof crypto !== 'undefined' && crypto.randomUUID)
            ? crypto.randomUUID()
            : String(Date.now());
        let nextID = 0;
        const actions = new Map();
        let overview = false;
        let selectAccount = false;

        function controlID(node) {
            if (!identities.has(node)) identities.set(node, pageID + '-' + ++nextID);
            const id = identities.get(node);
            actions.set(id, node);
            return id;
        }

        const labelOf = node => node?.textContent?.trim() || '';

        const buttonData = b => ({
            id: controlID(b),
            sourceID: b.id || '',
            label: b.title && b.matches('[role=option]')
                ? b.title
                : (labelOf(b) || b.getAttribute('aria-label') || b.title || ''),
            kind: b.matches('a[href]')
                ? 'link'
                : b.matches('[role=switch]')
                    ? 'toggle'
                    : b.matches('[aria-haspopup=listbox]')
                        ? 'picker'
                        : b.hasAttribute('aria-pressed')
                            ? 'segment'
                            : 'button',
            selected: ['aria-selected', 'aria-checked', 'aria-pressed']
                .some(attr => b.getAttribute(attr) === 'true'),
            disabled: b.disabled === true,
            danger: b.matches('.danger, [data-variant="destructive"]'),
        });

        function loginGate() {
            const cloud = document.querySelector('.cloud-home .empty');
            return Boolean(cloud?.querySelector(':scope > [data-console-action="sign-in"]')) ||
                Boolean(cloud?.querySelector(':scope > button.primary') && !cloud.querySelector('.empty-detail')) ||
                Boolean(document.querySelector('.portal-card a[href^="/v2/auth/login"]'));
        }

        function signedInCloudGroup() {
            const cloud = document.querySelector(cloudGroup);
            return cloud && !cloud.querySelector('.cloud-sign-in') && !document.querySelector('.cloud-home')
                ? cloud
                : null;
        }

        // Downloaded bundles predating Cloud history V1 still supply their rows through the web sidebar.
        const hasCloudHistoryV1 = () => typeof window.consoleCloudHistoryV1?.open === 'function';

        function conversations(container) {
            return Array.from(container.querySelectorAll('button.conversation-open[id]'))
                .filter(button => !button.closest('.conversation-children'))
                .map(button => ({
                    id: button.id,
                    title: (button.querySelector('.conversation-open-title') || button).textContent.trim(),
                    current: button.getAttribute('aria-current') === 'true',
                    channel: button.dataset.channel || null,
                }));
        }

        function workspaceRows() {
            return Array.from(document.querySelectorAll('aside .workspace-row'));
        }

        function projectContent(row) {
            const id = row.querySelector('button.workspace-disclosure')?.getAttribute('aria-controls');
            return id && document.getElementById(id);
        }

        function newWorkspaceChat(row) {
            return row.querySelector('.workspace-actions button.row-archive:not(.workspace-menu-button)');
        }

        function cloudAction(action) {
            const content = document.querySelector(cloudGroup);
            return content && document.getElementById(content.id.slice(0, -':content'.length) + ':' + action);
        }

        function sidebarTools() {
            return ['skills', 'scheduled', 'settings'].flatMap(id => {
                const button = document.querySelector('#sidebar-account-menu-content #sidebar-menu-' + id);
                return button ? [{ id, title: button.textContent.trim(), button }] : [];
            });
        }

        function safeHttpsUrl(raw) {
            if (!raw) return null;
            try {
                const url = new URL(raw, location.href);
                return url.protocol === 'https:' && !url.username && !url.password ? url.href : null;
            } catch (_) {
                return null;
            }
        }

        function accountIdentity() {
            const name = document.querySelector('#sidebar-account-menu-content [data-slot="dropdown-menu-label"]')?.textContent?.trim() || '';
            const avatar = safeHttpsUrl(document.getElementById('sidebar-account-avatar-image')?.getAttribute('src'));
            return { name, avatar };
        }

        const headerLabel = button => button.getAttribute('aria-label') || button.title || button.textContent.trim();

        function headerButtons(content) {
            if (!content) return [];
            return Array.from(content.querySelectorAll(
                ':scope > main > .topbar button, :scope > button.right-panel-toggle'
            )).filter(button =>
                !button.disabled &&
                !button.classList.contains('hidden') &&
                button.getClientRects().length &&
                headerLabel(button)
            );
        }

        function remoteWorkspaces() {
            let roster = {};
            try {
                roster = JSON.parse(
                    document.querySelector('button.sidebar-toggle[data-remote-roster]')?.dataset.remoteRoster || '{}'
                );
            } catch (_) {
                roster = {};
            }
            const devices = (roster.devices || []).filter(device => device.id?.startsWith('remote.'));
            const incompatible = new Set(devices
                .filter(device => device.projectNotice?.kind === 'incompatible')
                .map(device => device.id));
            const canBrowse = channel => channel?.startsWith('remote.') && !incompatible.has(channel);
            const work = document.querySelector(workGroup);
            const projects = Array.from(work?.querySelectorAll('.workspace-row') || []).flatMap(row => {
                const content = projectContent(row);
                const disclosure = row.querySelector('.workspace-disclosure');
                const channel = disclosure?.dataset.channel;
                const title = disclosure?.querySelector('.sidebar-label')?.textContent?.trim();
                if (!canBrowse(channel) || !content || !title) return [];
                const create = newWorkspaceChat(row);
                return [{
                    id: content.id,
                    title,
                    channel,
                    current: row.classList.contains('active'),
                    chats: conversations(content),
                    canCreate: Boolean(create && !create.disabled),
                    hasMore: Boolean(content.querySelector('.project-show-more')),
                }];
            });
            return {
                devices,
                projects,
                loading: roster.loading === true,
                error: roster.error ?? null,
            };
        }

        function catalog(cloud) {
            if (!cloud) return null;
            const status = cloud.querySelector('.conversation-row.placeholder');
            const create = cloudAction('primary');
            const importButton = cloudAction('import');
            const identity = accountIdentity();
            return {
                chats: hasCloudHistoryV1() ? [] : conversations(cloud),
                remote: remoteWorkspaces(),
                canCreate: Boolean(create && !create.disabled),
                canImport: Boolean(importButton && !importButton.disabled),
                notice: status?.querySelector('.sidebar-label')?.textContent?.trim() || '',
                canRetry: Boolean(status?.querySelector('button:enabled')),
                tools: sidebarTools().map(({ id, title, button }) => ({
                    id,
                    title,
                    enabled: !button.disabled,
                })),
                avatar: identity.avatar,
                account: identity.name,
                inWorkspace: Boolean(document.querySelector('aside .workspace-row.active')) ||
                    location.pathname.startsWith('/device/'),
            };
        }

        const settingsDialogSelector = '#settings-dialog, #management-dialog';
        const skillsDialogSelector = '#skills-dialog, #management-dialog';
        const authorizationLink = '#settings-panel-connectors .form-row-controls a.button[href][target="_blank"]';

        function activeSettingsDialog() {
            const dialog = document.querySelector('#settings-dialog[open]') ||
                document.querySelector('#management-dialog[open]');
            if (!dialog) return null;
            if (dialog.id === 'management-dialog' && dialog.querySelector('.skills-page')?.getClientRects().length) {
                return null;
            }
            if (document.querySelector(`dialog[open]:not(#${dialog.id})`)) return null;
            return dialog;
        }

        function settingsState() {
            const dialog = activeSettingsDialog();
            if (!dialog) return null;
            if (selectAccount) {
                selectAccount = false;
                const preferred = dialog.querySelector('#settings-tab-general:enabled') ||
                    dialog.querySelector('#settings-tab-account:enabled');
                if (preferred && preferred.getAttribute('aria-selected') !== 'true') preferred.click();
            }
            const tab = dialog.querySelector('.settings-tab[aria-selected="true"]');
            const panel = tab && document.getElementById(tab.getAttribute('aria-controls'));
            if (!panel || !panel.getClientRects().length || !dialog.contains(panel)) return null;
            const section = panel.querySelector('.form-section');
            const close = dialog.querySelector('[data-slot="dialog-close"]');
            if (!close) return null;
            const page = {
                overview,
                identity: accountIdentity(),
                title: labelOf(tab),
                section: panel.id,
                close: controlID(close),
                theme: document.documentElement.dataset.theme || 'system',
                sections: Array.from(dialog.querySelectorAll('.settings-tab'), buttonData),
            };
            const connectors = panel.id === 'settings-panel-connectors';
            const nativeFormPanels = dialog.id === 'settings-dialog'
                ? ['settings-panel-remote', 'settings-panel-connectors']
                : ['settings-panel-general', 'settings-panel-account', 'settings-panel-devices'];
            if (!nativeFormPanels.includes(panel.id) ||
                !section ||
                panel.querySelectorAll('.form-section').length !== 1 ||
                panel.querySelector('input,textarea,select') ||
                Array.from(panel.querySelectorAll('a[href]')).some(a => !a.matches(authorizationLink))) {
                return {
                    ...page,
                    hosted: true,
                    canvas: colorChannels(getComputedStyle(dialog).backgroundColor),
                    actions: [],
                    rows: [],
                    alerts: [],
                    picker: null,
                };
            }
            const rows = Array.from(section.querySelectorAll('.form-row:not([hidden])'), row => {
                const controls = row.querySelector('.form-row-controls');
                const texts = Array.from(controls?.children || [])
                    .filter(el => !el.matches('button,img,a') && !el.querySelector('button') &&
                        !(connectors && el.matches('.form-row-status')))
                    .map(labelOf)
                    .filter(Boolean);
                const img = controls?.querySelector('img.console-avatar');
                return {
                    id: controlID(row),
                    title: labelOf(row.querySelector('.form-row-label')),
                    detail: labelOf(row.querySelector('.form-row-description:not(.form-row-controls *)')),
                    values: texts,
                    avatar: safeHttpsUrl(img?.getAttribute('src')),
                    statuses: connectors ? Array.from(controls?.querySelectorAll('.form-row-status') || [], el => ({
                        text: labelOf(el),
                        kind: el.matches('code')
                            ? 'code'
                            : el.matches('.danger')
                                ? 'error'
                                : el.matches('.success')
                                    ? 'success'
                                    : 'status',
                    })) : [],
                    controls: Array.from(controls?.querySelectorAll('button:not([role=option]),a.button[href]') || [], buttonData),
                };
            });
            const trigger = panel.querySelector('button[aria-haspopup=listbox][aria-expanded=true]');
            const list = trigger && document.getElementById(trigger.getAttribute('aria-controls'));
            return {
                ...page,
                hosted: false,
                heading: connectors ? labelOf(section.querySelector('.form-section-header h2')) || null : null,
                actions: Array.from(section.querySelectorAll('.form-section-actions button'), buttonData),
                rows,
                alerts: Array.from(section.querySelectorAll('[role=alert]'))
                    .filter(el => !el.closest('.form-row'))
                    .map(labelOf),
                picker: list ? {
                    title: trigger.getAttribute('aria-label') || labelOf(trigger),
                    close: controlID(trigger),
                    options: Array.from(list.querySelectorAll('button[role=option]'), buttonData),
                } : null,
            };
        }

        function skillsDialog() {
            if (document.querySelector(`dialog[open]:not(${skillsDialogSelector}, #skill-detail-dialog)`)) return null;
            const detail = document.querySelector('#skill-detail-dialog:modal');
            if (detail) return detail;
            const list = document.querySelector('#skills-dialog:modal') ||
                document.querySelector('#management-dialog:modal');
            return list?.querySelector('.skills-page')?.getClientRects().length ? list : null;
        }

        function skillsBar(dialog) {
            if (!dialog) return null;
            const close = dialog.querySelector('[data-slot="dialog-close"]');
            const title = labelOf(dialog.querySelector('[data-slot="dialog-title"]'));
            if (!close || !title) return null;
            const detail = dialog.id === 'skill-detail-dialog';
            const refresh = detail ? null : dialog.querySelector('.skills-refresh');
            const tabs = Array.from(dialog.querySelectorAll('.skills-toolbar .skills-tab'));
            if (!detail && (!tabs.some(tab => tab.getAttribute('aria-selected') === 'true') || tabs.some(tab => tab.disabled))) {
                return null;
            }
            return {
                title,
                detail,
                theme: document.documentElement.dataset.theme || 'system',
                close: buttonData(close),
                refresh: refresh && buttonData(refresh),
                tabs: tabs.map(tab => ({
                    ...buttonData(tab),
                    label: Array.from(tab.children, labelOf).filter(Boolean).join(' ') || labelOf(tab),
                })),
            };
        }

        function updatePanels() {
            actions.clear();
            const root = document.documentElement;
            const dialog = owns('skills') ? null : skillsDialog();
            const skills = skillsBar(dialog);
            const page = skills || owns('settingsNavigation') ? null : settingsState();
            let mode = null;
            if (skills) mode = skills.detail ? 'detail' : 'list';
            if (page) mode = page.hosted && !page.overview ? 'toolbar' : 'settings';
            const message = { event: 'panel', mode, data: skills || page };
            const key = JSON.stringify(message);
            if (key === lastPanel) return;
            lastPanel = key;
            if (skills) root.dataset.androidSkillsBar = mode;
            else delete root.dataset.androidSkillsBar;
            root.toggleAttribute('data-android-settings-bar', mode === 'toolbar');
            post(message);
        }

        function update(sidebarChanged, inline) {
            if (!owns('page')) {
                const gate = loginGate();
                if (gate !== lastGate) {
                    lastGate = gate;
                    post({ event: 'login', visible: gate });
                }
            }

            // Provide a direct return link when a restored remote device is offline.
            const portal = document.querySelector('.portal-card:has([data-console-action="sign-out"], button.secondary)');
            if (portal && location.pathname.startsWith('/device/') && !portal.querySelector('a[href="/cloud"]')) {
                const home = document.createElement('a');
                home.href = '/cloud';
                home.className = 'portal-button-link';
                home.textContent = chinese ? '返回云端对话' : 'Back to cloud chats';
                portal.append(home);
            }

            const nativeDrawer = owns('sidebar');
            const covered = Boolean(document.querySelector('dialog[open]'));
            const button = nativeDrawer ? null : document.querySelector(toggleSelector);
            const cloud = nativeDrawer ? null : signedInCloudGroup();
            if (button && cloud &&
                (!button.hasAttribute('data-android-navigation') || button.getAttribute('aria-label') !== navLabel)) {
                button.dataset.androidNavigation = '';
                button.setAttribute('aria-label', navLabel);
                button.title = navLabel;
            }

            const rect = button?.getBoundingClientRect();
            const reachable = Boolean(
                rect &&
                rect.width > 0 &&
                rect.height > 0 &&
                !covered
            );
            // The chat menu still reads the Web header until its own capability migrates.
            const root = owns('chatHeader') ? null : nativeDrawer ? document.querySelector('.app') : cloud && button?.parentElement;
            const pane = root?.querySelector(':scope > .content:not(.panel-open):has(> main > .topbar)');
            const content = inline || pane?.querySelector(':scope > main > :is(#transcript, .transcript, .composer)')
                ? pane
                : null;
            if (content !== compactContent) {
                compactContent?.removeAttribute('data-android-chat-header');
                content?.setAttribute('data-android-chat-header', '');
                compactContent = content;
            }

            const anchor = cloud && reachable && !button.disabled ? button : null;
            if (anchor !== nativeAnchor) {
                if (nativeAnchor) {
                    nativeAnchor.removeAttribute('data-android-native-menu');
                    nativeAnchor.removeAttribute('aria-hidden');
                    nativeAnchor.removeAttribute('tabindex');
                }
                nativeAnchor = anchor;
                if (anchor) {
                    anchor.setAttribute('data-android-native-menu', '');
                    anchor.setAttribute('aria-hidden', 'true');
                    anchor.tabIndex = -1;
                }
            }

            updatePanels();

            const commands = (nativeDrawer ? !covered : reachable) ? headerButtons(content).map(headerLabel) : [];
            const menu = anchor ? { x: rect.x, y: rect.y, size: rect.width } : null;
            const theme = document.documentElement.dataset.theme || '';
            const canvas = colorChannels(getComputedStyle(document.documentElement).backgroundColor) ??
                colorChannels(getComputedStyle(document.body).backgroundColor);
            const placement = JSON.stringify([menu, theme, canvas, commands, covered]);
            if (cloud === lastGroup && (!cloud || !sidebarChanged) && placement === lastPlacement) return;
            lastGroup = cloud;
            const data = catalog(cloud);
            const serialized = JSON.stringify(data);
            if (serialized !== lastCatalog || placement !== lastPlacement) {
                lastCatalog = serialized;
                lastPlacement = placement;
                post({ event: 'update', data, menu, theme, canvas, commands, covered });
            }
        }

        function render() {
            if (!isConsole() || compatibility.signal.aborted) return;
            if (owns('page')) {
                update(sidebarChanged, false);
                sidebarChanged = false;
                return;
            }
            const page = document.querySelector(
                '.app > .content > main > :not(.topbar), body.frontend-crashed > #frontend-crash'
            );
            const ready = Boolean(page) && page.getAttribute('aria-busy') !== 'true';
            const inline = !ready && hadChat &&
                Boolean(page?.matches('.conversation-load-state, .navigation-notice')) &&
                Boolean(document.querySelector(toggleSelector)) &&
                Boolean(signedInCloudGroup());
            document.documentElement.toggleAttribute('data-android-inline-loading', inline);
            document.documentElement.toggleAttribute('data-android-pending-editor', inline && hadEditor);
            update(sidebarChanged, inline);
            sidebarChanged = false;
            if (ready) {
                hadChat = Boolean(compactContent);
                hadEditor = Boolean(compactContent?.querySelector('main > .composer textarea#task'));
            }
            const unavailable = ready && page.hasAttribute('data-route-unavailable');
            const chat = ready && page.matches('#transcript, .transcript');
            const state = JSON.stringify([location.href, ready, inline, unavailable, chat]);
            if (state !== loadState) {
                loadState = state;
                const message = {
                    event: ready ? 'ready' : 'loading',
                    href: location.href,
                    inline,
                    chat,
                    unavailable: unavailable ? (page.querySelector('p') || page).textContent.trim() : null,
                };
                if (!ready) {
                    post(message);
                } else {
                    requestAnimationFrame(() => requestAnimationFrame(() => {
                        if (state !== loadState) return;
                        if (location.href === message.href && page.isConnected && page.getAttribute('aria-busy') !== 'true') {
                            post(message);
                        } else {
                            loadState = undefined;
                            scheduleUpdate();
                        }
                    }));
                }
            }
        }

        let frame = 0;
        let sidebarChanged = true;
        function scheduleUpdate() {
            if (frame) return;
            frame = requestAnimationFrame(() => {
                frame = 0;
                render();
            });
        }

        document.addEventListener('click', event => {
            if (owns('sidebar') || bypass || !isConsole() || !event.target?.closest?.(toggleSelector)) return;
            const data = catalog(signedInCloudGroup());
            if (!data) return;
            event.preventDefault();
            event.stopImmediatePropagation();
            lastCatalog = JSON.stringify(data);
            post({ event: 'open', data });
        }, {capture: true, signal: compatibility.signal});

        document.addEventListener('close', event => {
            if ((event.target?.id === 'settings-dialog' || event.target?.id === 'management-dialog') && !event.target.open) {
                overview = false;
                selectAccount = false;
                scheduleUpdate();
            }
        }, {capture: true, signal: compatibility.signal});

        Object.defineProperty(window, '__openseekSettingsOverview', {
            configurable: true,
            value: () => {
                overview = true;
                selectAccount = true;
                scheduleUpdate();
            },
        });

        Object.defineProperty(window, '__openseekSettingsAction', {
            configurable: true,
            value: id => {
                const node = actions.get(id);
                const dialog = activeSettingsDialog();
                if (!dialog || !node?.isConnected || node.disabled ||
                    !(node instanceof HTMLButtonElement || (node.matches(authorizationLink) && ['https:', 'http:'].includes(node.protocol))) ||
                    (!node.getClientRects().length && !node.matches('.settings-tab,[data-slot="dialog-close"]')) ||
                    !dialog.contains(node)) {
                    return false;
                }
                if (node.matches('.settings-tab')) overview = false;
                node.click();
                scheduleUpdate();
                return true;
            },
        });

        Object.defineProperty(window, '__openseekSkillsAction', {
            configurable: true,
            value: id => {
                const node = actions.get(id);
                const dialog = skillsDialog();
                if (!dialog || !node?.isConnected || node.disabled || !dialog.contains(node) ||
                    !node.matches('[data-slot="dialog-close"], .skills-refresh, .skills-toolbar .skills-tab')) {
                    return false;
                }
                node.click();
                scheduleUpdate();
                return true;
            },
        });

        let refreshObserver = null;
        Object.defineProperty(window, '__openseekRefreshWorkspaces', {
            configurable: true,
            value: token => {
                if (refreshObserver) {
                    refreshObserver.disconnect();
                    refreshObserver = null;
                }
                const button = document.querySelector('[data-native-refresh-devices], #ios-refresh-devices');
                if (!isConsole() || !button) {
                    post({ event: 'refreshDone', token });
                    return false;
                }
                const generation = button.value;
                const alreadyLoading = button.disabled;
                let settled = false;
                const finish = () => {
                    if (settled) return;
                    settled = true;
                    if (refreshObserver) {
                        refreshObserver.disconnect();
                        refreshObserver = null;
                    }
                    window.removeEventListener('pagehide', finish);
                    post({ event: 'refreshDone', token });
                };
                refreshObserver = new MutationObserver(() => {
                    const current = document.querySelector('[data-native-refresh-devices], #ios-refresh-devices');
                    if (!current || (!current.disabled && (alreadyLoading || current.value !== generation))) {
                        finish();
                    }
                });
                refreshObserver.observe(document.documentElement, {
                    subtree: true,
                    childList: true,
                    attributes: true,
                    attributeFilter: ['disabled', 'value'],
                });
                window.addEventListener('pagehide', finish, { once: true });
                setTimeout(finish, 15000);
                if (!alreadyLoading) button.click();
                return true;
            },
        });

        Object.defineProperty(window, '__openseekNavAction', {
            configurable: true,
            value: (action, id) => {
                if (!isConsole()) return false;
                if (owns('sidebar') && action !== 'header') return false;
                if (action === 'header') {
                    if (owns('chatHeader')) return false;
                    if (!compactContent?.isConnected || document.querySelector('dialog[open]')) return false;
                    const button = headerButtons(compactContent).find(item => headerLabel(item) === id);
                    if (!button) return false;
                    button.click();
                    return true;
                }
                if (action === 'webSidebar') {
                    const button = document.querySelector(toggleSelector);
                    if (!button) return false;
                    bypass = true;
                    try { button.click(); } finally { bypass = false; }
                    return true;
                }
                const row = workspaceRows().find(r => projectContent(r)?.id === id);
                let button = null;
                switch (action) {
                    case 'chat':
                        button = document.getElementById(id);
                        if (!button?.matches('aside button.conversation-open') ||
                            (hasCloudHistoryV1() && !button.closest(workGroup))) return false;
                        break;
                    case 'tool':
                        button = sidebarTools().find(item => item.id === id)?.button || null;
                        break;
                    case 'newCloud':
                        button = cloudAction('primary');
                        break;
                    case 'importCloud':
                        button = cloudAction('import');
                        break;
                    case 'newWork':
                        button = row && newWorkspaceChat(row);
                        break;
                    case 'more':
                        button = row && projectContent(row)?.querySelector('.project-show-more');
                        break;
                    case 'retry':
                        button = document.querySelector(cloudGroup)?.querySelector('.conversation-row.placeholder button');
                        break;
                    default:
                        return false;
                }
                if (!button || button.disabled) return false;
                if (action === 'importCloud' || (action === 'tool' && id === 'skills')) {
                    document.querySelector(toggleSelector)?.focus({ preventScroll: true });
                }
                if (action === 'tool' && id === 'settings') {
                    window.__openseekSettingsOverview();
                }
                button.click();
                scheduleUpdate();
                return true;
            },
        });

        const options = {signal: compatibility.signal};
        window.addEventListener('resize', scheduleUpdate, options);
        window.visualViewport?.addEventListener('resize', scheduleUpdate, options);
        window.visualViewport?.addEventListener('scroll', scheduleUpdate, options);
        for (const event of ['toggle', 'transitionend', 'transitioncancel', 'animationend', 'animationcancel']) {
            document.addEventListener(event, scheduleUpdate, {capture: true, ...options});
        }

        const layoutObserver = new MutationObserver(records => {
            if (records.some(({ target, oldValue }) => !target.closest?.('#transcript') && target.getAttribute('style') !== oldValue)) {
                scheduleUpdate();
            }
        });
        layoutObserver.observe(document.documentElement, {
            subtree: true,
            attributes: true,
            attributeFilter: ['style'],
            attributeOldValue: true,
        });

        const panelObserver = new MutationObserver(records => {
            if (records.every(record => record.target.parentElement?.closest('#transcript'))) return;
            sidebarChanged ||= records.some(record =>
                record.attributeName === 'data-remote-roster' ||
                (record.target.nodeType === Node.ELEMENT_NODE ? record.target : record.target.parentElement)?.closest('aside')
            );
            scheduleUpdate();
        });
        panelObserver.observe(document.documentElement, {
            childList: true,
            subtree: true,
            characterData: true,
            attributes: true,
            attributeFilter: [
                'class', 'hidden', 'aria-busy', 'data-route-unavailable', 'aria-current',
                'disabled', 'src', 'open', 'data-theme', 'aria-selected', 'aria-checked',
                'aria-pressed', 'aria-expanded', 'title', 'aria-label', 'data-remote-roster',
            ],
        });

        observers.push(layoutObserver, panelObserver);
        render();
    }

    if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', boot, { once: true });
    } else {
        boot();
    }
})();

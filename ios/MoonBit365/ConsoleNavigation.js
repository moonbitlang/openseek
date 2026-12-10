// This script runs only in WebKit's isolated client world. The hosted console
// owns the catalog, device connections and routing; reuse its mounted controls.
(() => {
    function isConsole() {
        return location.origin === 'https://moonbit365.com' &&
            /^\/(cloud(?:\/|$)|device\/)/.test(location.pathname);
    }
    if (!isConsole() || document.documentElement.hasAttribute('data-seekmoon-account')) return;

    const bridge = window.webkit.messageHandlers.consoleNavigation;
    const cloudGroup = 'aside .sidebar-group-content[id^="section:cloud.chats:"]';
    const workGroup = 'aside .sidebar-group-content[id^="section:openseek.projects:"]';
    const toggle = '.app.sidebar-collapsed button.sidebar-toggle';
    const chinese = navigator.language.startsWith('zh');
    const navLabel = chinese ? '导航' : 'Navigation';
    const style = document.createElement('style');
    style.textContent = mobile.style;
    document.head.append(style);

    let bypass = false;
    let lastGroup;
    let lastCatalog;
    let deviceRefresh;
    let nativeAnchor;
    let lastPlacement;
    let lastGate;
    let loadState;
    let hadChat = false;
    let hadEditor = false;
    let compactContent;

    function loginGate() {
        const cloud = document.querySelector('.cloud-home .empty');
        return Boolean(cloud?.querySelector(':scope > [data-console-action="sign-in"]')) ||
            Boolean(document.querySelector('.portal-card a[href^="/v2/auth/login"]'));
    }

    function signedInCloudGroup() {
        const cloud = document.querySelector(cloudGroup);
        return cloud && !cloud.querySelector('.cloud-sign-in') && !document.querySelector('.cloud-home') ? cloud : null;
    }

    function projectConversations(container) {
        return Array.from(container.querySelectorAll('button.conversation-open[id]'))
            .filter(button => !button.closest('.conversation-children'))
            .map(button => ({
                id: button.id, title: (button.querySelector('.conversation-open-title') || button).textContent.trim(),
                current: button.getAttribute('aria-current') === 'true', channel: button.dataset.channel || null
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
            return button ? [{id, title: button.textContent.trim(), button}] : [];
        });
    }

    function avatarURL() {
        const src = document.getElementById('sidebar-account-avatar-image')?.getAttribute('src');
        if (!src || !URL.canParse(src, location.href)) return null;
        const url = new URL(src, location.href);
        return url.protocol === 'https:' && !url.username && !url.password ? url.href : null;
    }

    function accountIdentity() {
        return {name: document.querySelector('#sidebar-account-menu-content [data-slot="dropdown-menu-label"]')?.textContent.trim() || '', avatar: avatarURL()};
    }

    function headerButtons(content) {
        // A failed chat can be retried or left through the sidebar.
        if (!content || content.querySelector('main > .conversation-load-state.failed')) return [];
        return Array.from(content.querySelectorAll(
            ':scope > main > .topbar button, :scope > button.right-panel-toggle'
        )).filter(button => !button.disabled && !button.classList.contains('hidden') &&
            button.getClientRects().length && headerLabel(button));
    }

    const headerLabel = button => button.getAttribute('aria-label') || button.title || button.textContent.trim();

    function remoteWorkspaces() {
        const roster = JSON.parse(document.querySelector('button.sidebar-toggle[data-remote-roster]')?.dataset.remoteRoster || '{}');
        const devices = (roster.devices || []).filter(device => device.id.startsWith('remote.'));
        // A new handshake can invalidate project rows cached for the same computer.
        const incompatible = new Set(devices
            .filter(device => device.projectNotice?.kind === 'incompatible')
            .map(device => device.id));
        const canBrowse = channel => channel?.startsWith('remote.') && !incompatible.has(channel);
        const work = document.querySelector(workGroup);
        const projects = Array.from(work?.querySelectorAll('.workspace-row') || []).flatMap(row => {
            const content = projectContent(row);
            const disclosure = row.querySelector('.workspace-disclosure');
            const channel = disclosure?.dataset.channel;
            const title = disclosure?.querySelector('.sidebar-label')?.textContent.trim();
            if (!canBrowse(channel) || !content || !title) return [];
            const create = newWorkspaceChat(row);
            return [{
                id: content.id, title, channel, current: row.classList.contains('active'),
                chats: projectConversations(content), canCreate: Boolean(create && !create.disabled),
                hasMore: Boolean(content.querySelector('.project-show-more'))
            }];
        });
        return {devices, projects, loading: roster.loading === true, error: roster.error ?? null};
    }

    function catalog(cloud) {
        if (!cloud) return null;
        const status = cloud.querySelector('.conversation-row.placeholder');
        const create = cloudAction('primary');
        const importButton = cloudAction('import');
        const identity = accountIdentity();
        return {
            remote: remoteWorkspaces(), canCreate: Boolean(create && !create.disabled),
            canImport: Boolean(importButton && !importButton.disabled),
            notice: status?.querySelector('.sidebar-label')?.textContent.trim() || '',
            canRetry: Boolean(status?.querySelector('button:enabled')),
            tools: sidebarTools().map(({id, title, button}) => ({id, title, enabled: !button.disabled})),
            avatar: identity.avatar, account: identity.name,
            inWorkspace: Boolean(document.querySelector('aside .workspace-row.active')) || location.pathname.startsWith('/device/')
        };
    }

    function update(sidebarChanged, chatLayout) {
        const gate = loginGate();
        if (gate !== lastGate) {
            lastGate = gate;
            bridge.postMessage({event: 'login', visible: gate});
        }
        // A restored device can be offline before its sidebar even mounts.
        const portal = document.querySelector('.portal-card:has([data-console-action="sign-out"])');
        if (portal && location.pathname.startsWith('/device/') && !portal.querySelector('a[href="/cloud"]')) {
            const home = document.createElement('a');
            home.href = '/cloud';
            home.className = 'portal-button-link';
            home.textContent = chinese ? '返回云端对话' : 'Back to cloud chats';
            portal.append(home);
        }
        const button = document.querySelector(toggle);
        const cloud = signedInCloudGroup();
        if (button && cloud &&
            (!button.hasAttribute('data-ios-navigation') || button.getAttribute('aria-label') !== navLabel)) {
            button.dataset.iosNavigation = '';
            button.setAttribute('aria-label', navLabel);
            button.title = navLabel;
        }
        // Hit testing controls the native button and edge swipe. The signed-in
        // sidebar can supply its catalog even while another surface covers it.
        const rect = button?.getBoundingClientRect();
        const reachable = !!rect && button.contains(document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2));
        // A dialog makes the chat inert, but its header and composer are still
        // visible behind the backdrop. Keep layout tied to the mounted chat.
        const pane = mobile.nativeMenu && cloud && button ? button.parentElement.querySelector(
            ':scope > .content:not(.panel-open):has(> main > .topbar)'
        ) : null;
        const content = (chatLayout || pane?.querySelector(':scope > main > .composer')) ? pane : null;
        if (content !== compactContent) {
            compactContent?.removeAttribute('data-ios-chat-header');
            content?.setAttribute('data-ios-chat-header', '');
            compactContent = content;
        }
        const dialogs = document.querySelectorAll('dialog[open]');
        const covered = !!content && dialogs.length === 1 &&
            dialogs[0].matches(':modal:not(#settings-dialog, #skills-dialog, #skill-detail-dialog)');
        document.documentElement.toggleAttribute('data-ios-chat-dialog', covered);
        updateSurfaces();
        const behindWeb = covered && mobile.hostedGlass;
        document.documentElement.toggleAttribute('data-ios-covered-menu', behindWeb);
        const canSwipe = !!cloud && reachable && !button.disabled && !behindWeb;
        const viewport = window.visualViewport;
        const anchor = mobile.nativeMenu && cloud && (reachable || behindWeb) && !button.disabled &&
            consoleViewportFits() && (behindWeb || (!viewport?.offsetTop && !viewport?.offsetLeft)) ? button : null;
        if (anchor !== nativeAnchor) {
            if (nativeAnchor) {
                nativeAnchor.removeAttribute('data-ios-native-menu');
                nativeAnchor.removeAttribute('aria-hidden');
                nativeAnchor.removeAttribute('tabindex');
            }
            nativeAnchor = anchor;
            if (anchor) {
                anchor.setAttribute('data-ios-native-menu', '');
                anchor.setAttribute('aria-hidden', 'true');
                anchor.tabIndex = -1;
            }
        }
        const commands = reachable ? headerButtons(content).map(headerLabel) : [];
        const menu = anchor ? {x: rect.x, y: rect.y, size: rect.width, covered: behindWeb} : null;
        const theme = document.documentElement.dataset.theme || '';
        const canvas = (content && consoleColorChannels(getComputedStyle(content, '::before').color)) ??
            consoleColorChannels(getComputedStyle(document.documentElement).backgroundColor) ??
            consoleColorChannels(getComputedStyle(document.body).backgroundColor);
        const dialogDim = covered ? parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--ios-dialog-dim')) / 100 : null;
        const placement = JSON.stringify([menu, theme, canvas, dialogDim, commands, canSwipe]);
        if (cloud === lastGroup && (!cloud || !sidebarChanged) && placement === lastPlacement) return;
        lastGroup = cloud;
        const data = catalog(cloud);
        const serialized = JSON.stringify(data);
        if (serialized !== lastCatalog || placement !== lastPlacement) {
            lastCatalog = serialized;
            lastPlacement = placement;
            bridge.postMessage({event: 'update', data, menu, theme, canvas, dialogDim, commands, canSwipe});
        }
    }

    document.addEventListener('click', event => {
        if (bypass || !isConsole() || !event.target.closest?.(toggle)) return;
        const data = catalog(signedInCloudGroup());
        if (!data) return; // Changed or unsupported web layout keeps its own drawer.
        event.preventDefault();
        event.stopImmediatePropagation();
        lastCatalog = JSON.stringify(data);
        bridge.postMessage({event: 'open', data});
    }, true);

    window.consoleRefreshWorkspaces = () => {
        if (deviceRefresh) return deviceRefresh;
        const button = document.getElementById('ios-refresh-devices');
        if (!isConsole() || !button) return false;
        const generation = button.value;
        const alreadyLoading = button.disabled;
        deviceRefresh = new Promise(resolve => {
            const observer = new MutationObserver(() => {
                const current = document.getElementById(button.id);
                if (!current || (!current.disabled && (alreadyLoading || current.value !== generation))) finish();
            });
            function finish() {
                observer.disconnect();
                window.removeEventListener('pagehide', finish);
                resolve();
            }
            observer.observe(document.documentElement, {subtree: true, childList: true, attributes: true,
                attributeFilter: ['disabled', 'value']});
            window.addEventListener('pagehide', finish, {once: true});
            if (!alreadyLoading) button.click();
        }).finally(() => { deviceRefresh = null; });
        return deviceRefresh;
    };

    window.consoleNavigationAction = (action, id) => {
        if (!isConsole()) return false;
        if (action === 'header') {
            if (!compactContent?.isConnected || document.querySelector('dialog[open]')) return false;
            const button = headerButtons(compactContent).find(item => headerLabel(item) === id);
            if (!button) return false;
            button.click();
            return true;
        }
        if (action === 'webSidebar') {
            const button = document.querySelector(toggle);
            if (!button) return false;
            bypass = true;
            try { button.click(); } finally { bypass = false; }
            return true;
        }
        const row = workspaceRows().find(row => projectContent(row)?.id === id);
        let button;
        switch (action) {
        case 'chat':
            button = document.getElementById(id);
            if (!button?.matches('button.conversation-open') || !button.closest(workGroup)) return false;
            break;
        case 'tool': button = sidebarTools().find(item => item.id === id)?.button; break;
        case 'newCloud': button = cloudAction('primary'); break;
        case 'importCloud': button = cloudAction('import'); break;
        case 'newWork': button = row && newWorkspaceChat(row); break;
        case 'more': button = row && projectContent(row).querySelector('.project-show-more'); break;
        case 'retry': button = document.querySelector(cloudGroup)?.querySelector('.conversation-row.placeholder button'); break;
        default: return false;
        }
        if (!button || button.disabled) return false;
        // showModal restores DOM focus on dismissal. The native drawer has
        // already dismissed the keyboard, so return to its anchor, not the draft.
        if (action === 'importCloud' || (action === 'tool' && id === 'skills')) {
            document.querySelector(toggle)?.focus({preventScroll: true});
        }
        if (action === 'tool' && id === 'settings') window.consoleSettingsOverview();
        button.click();
        return true;
    };

    // The shared app mounts its sidebar and header before it resolves a restored
    // route. Wait for the page itself, including a terminal error with recovery.
    function render() {
        if (!isConsole()) return;
        const page = document.querySelector('.app > .content > main > :not(.topbar), body.frontend-crashed > #frontend-crash');
        const ready = !!page && page.getAttribute('aria-busy') !== 'true';
        const chat = ready && page.matches('#transcript, .transcript, .transcript-stage:has(> #transcript)');
        const failed = ready && page.matches('.conversation-load-state.failed');
        const inline = !ready && hadChat && !!page?.matches('.conversation-load-state, .navigation-notice') &&
            !!document.querySelector(toggle) && !!signedInCloudGroup();
        document.documentElement.toggleAttribute('data-ios-inline-loading', inline);
        document.documentElement.toggleAttribute('data-ios-pending-editor', inline && hadEditor);
        update(sidebarChanged, chat || failed || inline);
        sidebarChanged = false;
        if (ready) {
            hadChat = !!compactContent;
            hadEditor = !!compactContent?.querySelector('main > .composer textarea#task');
        }
        const unavailable = ready && page.hasAttribute('data-route-unavailable');
        // Two pending routes can have the same presentation but different retry destinations.
        const state = JSON.stringify([location.href, ready, inline, unavailable, chat]);
        if (state !== loadState) {
            loadState = state;
            const message = {event: ready ? 'ready' : 'loading', href: location.href, inline, chat,
                unavailable: unavailable ? (page.querySelector('p') || page).textContent.trim() : null};
            if (!ready) bridge.postMessage(message);
            else requestAnimationFrame(() => requestAnimationFrame(() => {
                // The first render can run at document end. Give WebKit a paint
                // with the destination in place before releasing the native cover.
                if (state !== loadState) return;
                if (location.href === message.href && page.isConnected && page.getAttribute('aria-busy') !== 'true') {
                    bridge.postMessage(message);
                } else {
                    loadState = undefined;
                    scheduleUpdate();
                }
            }));
        }
    }

    let frame;
    let sidebarChanged = true;
    function scheduleUpdate() {
        if (frame) return;
        frame = requestAnimationFrame(() => {
            frame = null;
            render();
        });
    }
    window.addEventListener('resize', scheduleUpdate);
    window.visualViewport?.addEventListener('resize', scheduleUpdate);
    window.visualViewport?.addEventListener('scroll', scheduleUpdate);
    for (const event of ['toggle', 'transitionend', 'transitioncancel', 'animationend', 'animationcancel']) {
        document.addEventListener(event, scheduleUpdate, true);
    }
    // An inline style can reveal the button without changing the sidebar.
    // Glass layout also writes CSS properties, sometimes with the same value.
    new MutationObserver(records => {
        if (records.some(({target, oldValue}) => !target.closest('#transcript') && target.getAttribute('style') !== oldValue)) {
            scheduleUpdate();
        }
    }).observe(document.documentElement, {subtree: true, attributes: true, attributeFilter: ['style'], attributeOldValue: true});
    new MutationObserver(records => {
        if (records.every(record => record.target.parentElement?.closest('#transcript'))) return;
        sidebarChanged ||= records.some(record => record.attributeName === 'data-remote-roster' ||
            (record.target.nodeType === Node.ELEMENT_NODE ? record.target : record.target.parentElement)?.closest('aside'));
        scheduleUpdate();
    }).observe(document.documentElement, {
        childList: true, subtree: true, characterData: true, attributes: true,
        attributeFilter: ['class', 'hidden', 'aria-busy', 'data-route-unavailable', 'aria-current', 'disabled', 'src', 'open', 'data-theme',
            'aria-selected', 'aria-checked', 'aria-pressed', 'aria-expanded', 'title', 'aria-label', 'data-remote-roster',
            'data-draft-owner', 'data-draft-value', 'data-draft-history', 'data-draft-prediction', 'data-ios-sending', 'placeholder', 'readonly']
    });
    const updateSurfaces = installConsoleSurfaces(mobile, bridge, scheduleUpdate, accountIdentity);
    render();
})();

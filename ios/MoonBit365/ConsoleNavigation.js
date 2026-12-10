// This script runs only in WebKit's isolated client world. The hosted console
// publishes drawer state in the page world. Here we measure the UIKit overlays.
(() => {
    function isConsole() {
        return location.origin === 'https://moonbit365.com' &&
            /^\/(cloud(?:\/|$)|device\/)/.test(location.pathname);
    }
    if (!isConsole() || document.documentElement.hasAttribute('data-seekmoon-account')) return;

    const bridge = window.webkit.messageHandlers.consoleNavigation;
    const chinese = navigator.language.startsWith('zh');
    const style = document.createElement('style');
    style.textContent = mobile.style;
    document.head.append(style);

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

    function headerButtons(content) {
        // A failed chat can be retried or left through the sidebar.
        if (!content || content.querySelector('main > .conversation-load-state.failed')) return [];
        return Array.from(content.querySelectorAll(
            ':scope > main > .topbar button, :scope > button.right-panel-toggle'
        )).filter(button => !button.disabled && !button.classList.contains('hidden') &&
            button.getClientRects().length && headerLabel(button));
    }

    const headerLabel = button => button.getAttribute('aria-label') || button.title || button.textContent.trim();

    function update(chatLayout) {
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
        const button = document.getElementById('native-sidebar-toggle');
        const rect = button?.getBoundingClientRect();
        const reachable = !!rect && button.contains(document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2));
        // A dialog makes the chat inert, but its header and composer are still
        // visible behind the backdrop. Keep layout tied to the mounted chat.
        const pane = mobile.nativeMenu && button ? button.parentElement.querySelector(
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
        const canSwipe = reachable && !button.disabled && !behindWeb;
        const viewport = window.visualViewport;
        const anchor = mobile.nativeMenu && (reachable || behindWeb) && !button.disabled &&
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
        if (placement !== lastPlacement) {
            lastPlacement = placement;
            bridge.postMessage({event: 'update', menu, theme, canvas, dialogDim, commands, canSwipe});
        }
    }

    window.consoleHeaderAction = id => {
        if (!isConsole() || !compactContent?.isConnected || document.querySelector('dialog[open]')) return false;
        const button = headerButtons(compactContent).find(item => headerLabel(item) === id);
        if (!button) return false;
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
            !!document.getElementById('native-sidebar-toggle');
        document.documentElement.toggleAttribute('data-ios-inline-loading', inline);
        document.documentElement.toggleAttribute('data-ios-pending-editor', inline && hadEditor);
        update(chat || failed || inline);
        if (ready) {
            hadChat = !!compactContent;
            hadEditor = !!compactContent?.querySelector('[data-native-draft]');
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
        scheduleUpdate();
    }).observe(document.documentElement, {
        childList: true, subtree: true, characterData: true, attributes: true,
        attributeFilter: ['class', 'hidden', 'aria-busy', 'data-route-unavailable', 'id', 'aria-current', 'disabled', 'src', 'open', 'data-theme',
            'aria-selected', 'aria-checked', 'aria-pressed', 'aria-expanded', 'title', 'aria-label']
    });
    const updateSurfaces = installConsoleSurfaces(mobile, bridge, scheduleUpdate);
    render();
})();

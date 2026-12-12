// This script runs only in WebKit's isolated client world. The hosted console
// publishes drawer state in the page world. Here we measure the UIKit overlays.
(() => {
    function isConsole() {
        return location.origin === 'https://moonbit365.com' &&
            /^\/(cloud(?:\/|$)|device\/)/.test(location.pathname);
    }
    if (!isConsole() || document.documentElement.hasAttribute('data-seekmoon-account')) return;

    const bridge = window.webkit.messageHandlers.consoleNavigation;
    function hasNavigation() {
        return ['sidebar', 'presentation', 'settingsNavigation'].every(consoleHasPresenter);
    }
    function fullyNegotiated() {
        return hasNavigation() && consoleHasPresenter('appearance') &&
            (!mobile.hostedGlass || consoleHasPresenter('hostedSurfaces'));
    }
    if (fullyNegotiated()) return;

    let nativeAnchor;
    let lastPlacement;
    function update() {
        if (!isConsole()) return;
        const button = consoleHasPresenter('sidebar') ? null : document.getElementById('native-sidebar-toggle');
        const rect = button?.getBoundingClientRect();
        const reachable = !!rect && button.contains(document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2));
        const content = mobile.nativeMenu && button ? document.querySelector('[data-native-chat-layout]') : null;
        const dialogs = consoleHasPresenter('presentation') ? [] : document.querySelectorAll('dialog[open]');
        const covered = !!content && dialogs.length === 1 &&
            dialogs[0].matches(':modal:not(#settings-dialog, #skills-dialog, #skill-detail-dialog)');
        document.documentElement.toggleAttribute('data-ios-chat-dialog', covered);
        surfaces.update();
        const behindWeb = covered && mobile.hostedGlass;
        document.documentElement.toggleAttribute('data-ios-covered-menu', behindWeb);
        const canSwipe = reachable && !button.disabled && !behindWeb;
        const viewport = window.visualViewport;
        const anchor = mobile.nativeMenu && (reachable || behindWeb) && !button.disabled &&
            consoleViewportFits() && (behindWeb || (!viewport?.offsetTop && !viewport?.offsetLeft)) ? button : null;
        if (anchor !== nativeAnchor) {
            releaseConsoleAnchor(nativeAnchor, 'data-ios-native-menu');
            nativeAnchor = anchor;
            if (anchor) {
                anchor.setAttribute('data-ios-native-menu', '');
                anchor.setAttribute('aria-hidden', 'true');
                anchor.tabIndex = -1;
            }
        }
        const menu = anchor ? {x: rect.x, y: rect.y, size: rect.width, covered: behindWeb} : null;
        const theme = document.documentElement.dataset.theme || '';
        const canvas = (content && consoleColorChannels(getComputedStyle(content, '::before').color)) ??
            consoleColorChannels(getComputedStyle(document.documentElement).backgroundColor) ??
            consoleColorChannels(getComputedStyle(document.body).backgroundColor);
        const dialogDim = covered ? parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--ios-dialog-dim')) / 100 : null;
        const modal = dialogs.length > 0;
        const placement = JSON.stringify([menu, theme, canvas, dialogDim, canSwipe, modal]);
        if (placement !== lastPlacement) {
            lastPlacement = placement;
            bridge.postMessage({event: 'update', menu, theme, canvas, dialogDim, canSwipe, modal});
        }
    }

    let frame;
    function scheduleUpdate() {
        if (frame || listeners.signal.aborted) return;
        frame = requestAnimationFrame(() => {
            frame = null;
            update();
        });
    }
    const listeners = new AbortController();
    const options = {signal: listeners.signal};
    window.addEventListener('resize', scheduleUpdate, options);
    window.visualViewport?.addEventListener('resize', scheduleUpdate, options);
    window.visualViewport?.addEventListener('scroll', scheduleUpdate, options);
    matchMedia('(prefers-color-scheme: dark)').addEventListener('change', scheduleUpdate, options);
    const legacyEvents = ['toggle', 'transitionend', 'transitioncancel', 'animationend', 'animationcancel'];
    for (const event of legacyEvents) {
        document.addEventListener(event, scheduleUpdate, true);
    }
    // An inline style can reveal the button without changing the sidebar.
    // Glass layout also writes CSS properties, sometimes with the same value.
    const legacyStyles = new MutationObserver(records => {
        if (records.some(({target, oldValue}) => !target.closest('#transcript') && target.getAttribute('style') !== oldValue)) {
            scheduleUpdate();
        }
    });
    legacyStyles.observe(document.documentElement, {subtree: true, attributes: true, attributeFilter: ['style'], attributeOldValue: true});
    const legacyTree = new MutationObserver(records => {
        if (records.every(record => record.attributeName !== 'data-native-transcript-jump' &&
            record.target.parentElement?.closest('#transcript'))) return;
        scheduleUpdate();
    });
    legacyTree.observe(document.documentElement, {
        childList: true, subtree: true, characterData: true, attributes: true,
        attributeFilter: ['class', 'hidden', 'data-native-page', 'data-native-chat-layout', 'id', 'aria-current', 'disabled', 'src', 'open', 'data-theme',
            'data-native-settings-page', 'data-native-settings-devices', 'data-native-settings-mcp', 'data-native-transcript-jump',
            'aria-selected', 'aria-checked', 'aria-pressed', 'aria-expanded', 'title', 'aria-label']
    });
    const surfaces = installConsoleSurfaces(mobile, bridge);
    function retireNegotiated() {
        surfaces.retireNegotiated();
        if (!hasNavigation()) return;
        const complete = fullyNegotiated();
        if (complete || !mobile.hostedGlass || consoleHasPresenter('transcript')) {
            legacyStyles.disconnect();
            legacyTree.disconnect();
            for (const event of legacyEvents) document.removeEventListener(event, scheduleUpdate, true);
        }
        if (complete) {
            rootChanges.disconnect();
            listeners.abort();
            cancelAnimationFrame(frame);
            releaseConsoleAnchor(nativeAnchor, 'data-ios-native-menu');
            document.documentElement.removeAttribute('data-ios-chat-dialog');
            document.documentElement.removeAttribute('data-ios-covered-menu');
        }
    }
    const rootChanges = new MutationObserver(records => {
        if (records.some(record => record.attributeName === 'data-seekmoon-mobile-shell')) retireNegotiated();
        scheduleUpdate();
    });
    rootChanges.observe(document.documentElement, {
        attributes: true, attributeFilter: ['data-theme', 'data-seekmoon-mobile-shell']
    });
    retireNegotiated();
    update();
})();

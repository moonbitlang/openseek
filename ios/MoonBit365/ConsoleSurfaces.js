// Layout and modal presentation for the hosted console, in WebKit's isolated world.
function consoleHasPresenter(domain) {
    return (document.documentElement.dataset.seekmoonMobileShell || '').split(' ').includes(domain);
}

function releaseConsoleAnchor(anchor, attribute) {
    if (!anchor) return;
    anchor.removeAttribute(attribute);
    anchor.removeAttribute('aria-hidden');
    anchor.removeAttribute('tabindex');
}

function consoleViewportFits() {
    // WebKit can still report scale > 1 after dismissing skill search even
    // when the full layout fits. Match native controls to the visible width.
    const viewport = window.visualViewport;
    return !viewport || Math.abs(viewport.width - document.documentElement.clientWidth) < 1;
}

function consoleColorChannels(cssColor) {
    const rgb = cssColor.match(/^rgb\((\d+),\s*(\d+),\s*(\d+)\)$/);
    return rgb ? rgb.slice(1).map(Number) : null;
}

// Register the web-owned controls with UIKit. The DOM still owns the form,
// file picker and tab strip, including their keyboard behavior.
function installHostedGlass(bridge) {
    const root = document.documentElement;
    const transfers = '#session-import-dialog, #conversation-export-dialog, #file-share-dialog';
    const contrast = matchMedia('(prefers-contrast: more)');
    const reduced = matchMedia('(prefers-reduced-transparency: reduce)');
    const listeners = new AbortController();
    const {signal} = listeners;
    let frame, last, jumpAnchor, jump, transfer, token, opening;
    let keyboardMoving = false, keyboardVisible = false;
    let observed = [];
    const resize = new ResizeObserver(schedule);
    let containers = [];
    const changes = new MutationObserver(schedule);
    function schedule() {
        if (!frame && !signal.aborted) frame = requestAnimationFrame(() => { frame = 0; update(); });
    }
    window.consoleTransferKeyboard = (moving, visible) => {
        keyboardMoving = moving;
        keyboardVisible = visible;
        if (opening || transfer) schedule();
    };
    function bounds(node) {
        if (!node || getComputedStyle(node).visibility !== 'visible') return null;
        const {x, y, width, height} = node.getBoundingClientRect();
        return width > 0 && height > 0 && x < innerWidth && y < innerHeight && x + width > 0 && y + height > 0
            ? {x, y, width, height} : null;
    }
    const appearance = () => ['dark', 'light'].includes(root.dataset.theme) ? root.dataset.theme :
        matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
    document.addEventListener('beforetoggle', event => {
        const dialog = event.target;
        if (!dialog.matches?.(transfers)) return;
        if (event.newState === 'open' && !document.querySelector('dialog:modal') && consoleViewportFits() &&
            !root.hasAttribute('data-ios-opaque') && !contrast.matches && !reduced.matches) {
            opening = {dialog, token: crypto.randomUUID(), width: innerWidth, theme: appearance()};
            bridge.postMessage({event: 'transferBackdrop', token: opening.token});
        }
        schedule();
    }, {capture: true, signal});
    function setTransfer(node) {
        const next = node && opening?.dialog === node && opening.width === innerWidth && opening.theme === appearance()
            ? opening.token : null;
        if (node === transfer && token === next) return;
        root.removeAttribute('data-ios-transfer-glass');
        root.querySelectorAll('[data-ios-transfer-pane]').forEach(pane => {
            pane.removeAttribute('data-ios-transfer-pane');
            pane.style.removeProperty('--ios-transfer-in-pane');
        });
        transfer = node;
        token = next;
        if (token) root.dataset.iosTransferGlass = 'pending';
    }
    window.consoleGlassPrepared = (id, available) => {
        if (id !== token || root.dataset.iosTransferGlass !== 'pending') return false;
        root.dataset.iosTransferGlass = available ? 'shown' : 'web';
        schedule();
        return true;
    };
    function reachableJump(node) {
        const r = bounds(node);
        return r && !document.querySelector('dialog:modal, [popover]:popover-open') &&
            node.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2));
    }
    function update() {
        if (opening && !opening.dialog.matches(':modal')) {
            opening = null;
            bridge.postMessage({event: 'transferBackdrop', token: null});
        }
        const fits = consoleViewportFits() && !visualViewport?.offsetLeft && !visualViewport?.offsetTop;
        const dialogs = document.querySelectorAll('dialog[open]');
        const modal = dialogs.length === 1 && dialogs[0].matches(':modal') ? dialogs[0] : null;
        const app = modal?.matches(transfers) && (modal.closest('.app') || document.getElementById('app'));
        const opaque = root.hasAttribute('data-ios-opaque') || contrast.matches || reduced.matches;
        const theme = root.dataset.theme || 'system';
        const editableField = modal?.querySelector(':focus:read-write');
        // WebKit moves editable fields with the software keyboard. Let it draw
        // the whole form until UIKit and WebKit agree on the resting viewport.
        setTransfer(fits && !opaque && !keyboardMoving && (!editableField || keyboardVisible) && app ? modal : null);
        const rect = bounds(transfer);
        if (rect && token) {
            const style = root.style;
            style.setProperty('--ios-transfer-size', rect.width + 'px ' + rect.height + 'px');
            style.setProperty('--ios-transfer-position', rect.x + 'px ' + rect.y + 'px');
            // A mask on a dialog ancestor also masks its top-layer contents in
            // WebKit. Punch out just the background panes, never the dialog tree.
            for (const pane of app.children) {
                if (pane.tagName === 'DIALOG' || pane.contains(transfer)) continue;
                const r = pane.getBoundingClientRect();
                pane.style.setProperty('--ios-transfer-in-pane', (rect.x - r.x) + 'px ' + (rect.y - r.y) + 'px');
                pane.toggleAttribute('data-ios-transfer-pane', true);
            }
        }
        jumpAnchor = consoleHasPresenter('transcript') ? null : document.querySelector('[data-native-transcript-jump]');
        const next = fits && !dialogs.length && jumpAnchor && reachableJump(jumpAnchor) ? jumpAnchor : null;
        if (next !== jump) {
            releaseConsoleAnchor(jump, 'data-ios-jump');
            jump = next;
            if (jump) { jump.dataset.iosJump = ''; jump.setAttribute('aria-hidden', 'true'); jump.tabIndex = -1; }
        }
        const file = fits && !opaque && !dialogs.length ? document.querySelector('.content.panel-open > .editor .editor-tabsbar') : null;
        const fileRect = bounds(file);
        if (fileRect) root.style.setProperty('--ios-file-bar-height', fileRect.height + 'px');
        root.toggleAttribute('data-ios-file-glass', !!fileRect);
        const nodes = [transfer, jumpAnchor, file].filter(Boolean);
        if (nodes.length !== observed.length || nodes.some((node, i) => node !== observed[i])) {
            resize.disconnect();
            nodes.forEach(node => resize.observe(node));
            observed = nodes;
        }
        // File chrome and transfer forms are still web-owned. Watch their
        // containers for navigation and mounting without observing chat rows.
        if (consoleHasPresenter('settingsNavigation')) {
            const content = document.querySelector('.content');
            const nextContainers = [document.body, document.getElementById('app'), document.querySelector('.app'),
                content, content?.querySelector(':scope > .editor'), transfer?.parentElement].filter(Boolean);
            if (nextContainers.length !== containers.length || nextContainers.some((node, i) => node !== containers[i])) {
                changes.disconnect();
                for (const node of nextContainers) changes.observe(node, {childList:true, attributes:true, attributeFilter:['class','hidden']});
                containers = nextContainers;
            }
        }
        const data = {theme, file: fileRect,
            jump: jump ? {token: jump.dataset.nativeTranscriptJump, rect: bounds(jump)} : null,
            transfer: token && root.dataset.iosTransferGlass !== 'web' && rect ? {token, rect} : null};
        const key = JSON.stringify(data);
        if (last !== key) { last = key; bridge.postMessage({event: 'glass', data}); }
    }
    contrast.addEventListener('change', schedule, {signal});
    reduced.addEventListener('change', schedule, {signal});
    document.addEventListener('focusin', schedule, {signal});
    document.addEventListener('focusout', schedule, {signal});
    const opacity = new MutationObserver(schedule);
    opacity.observe(root, {attributes: true, attributeFilter: ['data-ios-opaque']});
    document.addEventListener('scroll', () => { if (jumpAnchor || transfer) schedule(); }, {capture: true, passive: true, signal});
    document.addEventListener('transitionend', event => {
        if (transfer || event.target.matches?.('.editor, .content')) schedule();
    }, {capture: true, signal});
    return {update, stop() {
        listeners.abort();
        cancelAnimationFrame(frame);
        resize.disconnect();
        changes.disconnect();
        opacity.disconnect();
        releaseConsoleAnchor(jump, 'data-ios-jump');
        if (transfer) setTransfer(null);
        delete window.consoleTransferKeyboard;
        delete window.consoleGlassPrepared;
    }};
}

function installConsoleSurfaces(mobile, bridge) {
    const root = document.documentElement;
    let hostedGlass = mobile.hostedGlass && !consoleHasPresenter('hostedSurfaces') ? installHostedGlass(bridge) : null;
    let lastPanel, panelMode, panelFrame, panelMessage;

    function retireNegotiated() {
        if (consoleHasPresenter('hostedSurfaces')) {
            hostedGlass?.stop();
            hostedGlass = null;
        }
        if (consoleHasPresenter('settingsNavigation')) {
            cancelAnimationFrame(panelFrame);
            root.removeAttribute('data-ios-settings-bar');
        }
    }

    function settings() {
        const dialogs = document.querySelectorAll('dialog[open]');
        const dialog = dialogs.length === 1 && dialogs[0];
        if (!dialog || !dialog.hasAttribute('data-native-settings-page')) return null;
        const nativeDevices = dialog.hasAttribute('data-native-settings-devices');
        const nativeMCP = dialog.hasAttribute('data-native-settings-mcp');
        const hosted = !nativeDevices && !nativeMCP;
        return {section: dialog.dataset.nativeSettingsPage, theme: root.dataset.theme || 'system',
            nativeDevices, nativeMCP, hosted, canvas: hosted ? consoleColorChannels(getComputedStyle(dialog).backgroundColor) : null};
    }

    function update() {
        hostedGlass?.update();
        if (consoleHasPresenter('settingsNavigation')) return;
        const page = settings();
        const mode = page ? (page.hosted && page.section !== 'overview' ? 'toolbar' : 'settings') : null;
        const message = {event: 'panel', mode, data: page};
        const key = JSON.stringify(message);
        if (key === lastPanel) return;
        lastPanel = key;
        root.toggleAttribute('data-ios-settings-bar', mode === 'toolbar');
        panelMessage = message;
        const revealsPage = panelMode && panelMode !== mode;
        panelMode = mode;
        // Keep the outgoing native surface in place while WebKit paints the
        // editor or conversation that the smaller toolbar will expose.
        if (panelFrame) return;
        if (revealsPage) panelFrame = requestAnimationFrame(() => {
            panelFrame = 0;
            bridge.postMessage(panelMessage);
        });
        else bridge.postMessage(message);
    }
    return {update, retireNegotiated};
}

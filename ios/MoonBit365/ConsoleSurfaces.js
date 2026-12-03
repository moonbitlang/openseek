// Loaded in the isolated console world. UIKit provides the glass behind the
// editor, while WebKit retains the caret, selection, IME and attachment actions.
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
// file picker, tab strip and scroll action, including their keyboard behavior.
function installHostedGlass(bridge) {
    const root = document.documentElement;
    const transfers = '#session-import-dialog, #conversation-export-dialog, #file-share-dialog';
    const contrast = matchMedia('(prefers-contrast: more)');
    const reduced = matchMedia('(prefers-reduced-transparency: reduce)');
    let frame, last, jump, transfer, token, opening;
    let keyboardMoving = false, keyboardVisible = false;
    let observed = [];
    const resize = new ResizeObserver(schedule);
    function schedule() {
        if (!frame) frame = requestAnimationFrame(() => { frame = 0; update(); });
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
    }, true);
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
    window.consoleJumpLatest = () => {
        if (!jump?.isConnected || !reachableJump(jump)) return false;
        jump.click();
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
        const candidate = fits && !dialogs.length && document.querySelector('#transcript .jump-latest');
        const next = candidate && reachableJump(candidate) ? candidate : null;
        if (next !== jump) {
            if (jump) { jump.removeAttribute('data-ios-jump'); jump.removeAttribute('aria-hidden'); jump.removeAttribute('tabindex'); }
            jump = next;
            if (jump) { jump.dataset.iosJump = ''; jump.setAttribute('aria-hidden', 'true'); jump.tabIndex = -1; }
        }
        const file = fits && !opaque && !dialogs.length ? document.querySelector('.content.panel-open > .editor .editor-tabsbar') : null;
        const fileRect = bounds(file);
        if (fileRect) root.style.setProperty('--ios-file-bar-height', fileRect.height + 'px');
        root.toggleAttribute('data-ios-file-glass', !!fileRect);
        const nodes = [transfer, jump, file].filter(Boolean);
        if (nodes.length !== observed.length || nodes.some((node, i) => node !== observed[i])) {
            resize.disconnect();
            nodes.forEach(node => resize.observe(node));
            observed = nodes;
        }
        const data = {theme, file: fileRect,
            jump: bounds(jump), label: jump?.title,
            transfer: token && root.dataset.iosTransferGlass !== 'web' && rect ? {token, rect} : null};
        const key = JSON.stringify(data);
        if (last !== key) { last = key; bridge.postMessage({event: 'glass', data}); }
    }
    contrast.addEventListener('change', schedule);
    reduced.addEventListener('change', schedule);
    document.addEventListener('focusin', schedule);
    document.addEventListener('focusout', schedule);
    new MutationObserver(schedule).observe(root, {attributes: true, attributeFilter: ['data-ios-opaque']});
    document.addEventListener('scroll', () => { if (jump || transfer) schedule(); }, {capture: true, passive: true});
    document.addEventListener('transitionend', event => {
        if (transfer || event.target.matches?.('.editor, .content')) schedule();
    }, true);
    return update;
}

function installConsoleSurfaces(mobile, bridge, scheduleUpdate, accountIdentity) {
    const root = document.documentElement;
    const hostedGlass = mobile.hostedGlass ? installHostedGlass(bridge) : null;
    installOutgoingPreview();
    const media = matchMedia('(prefers-color-scheme: dark)');
    media.addEventListener('change', scheduleUpdate);
    let composer, lastComposer, lastPanel, panelMode, panelFrame, panelMessage;
    const resize = new ResizeObserver(scheduleUpdate);
    function updateComposer() {
        if (!mobile.glassMenu) return;
        const card = document.querySelector('#app main > .composer .composer-inner:has(textarea#task)');
        if (composer !== card) {
            if (composer) resize.unobserve(composer);
            composer = card;
            if (card) resize.observe(card);
        }
        const r = card?.getBoundingClientRect();
        const covered = root.hasAttribute('data-ios-chat-dialog');
        const active = r?.width > 0 && r.height > 0 && (covered || !document.querySelector('dialog[open]')) &&
            consoleViewportFits();
        // Use the hosted canvas color in the safe areas and under the material.
        // This probe still resolves the theme after the web canvas is transparent.
        let data = null;
        if (active) {
            const color = consoleColorChannels(getComputedStyle(card, '::before').color);
            if (color) {
                const theme = ['light', 'dark'].includes(root.dataset.theme) ? root.dataset.theme :
                    media.matches ? 'dark' : 'light';
                // The keyboard changes the viewport height. Its bottom gap stays
                // the same even while UIKit and WebKit are on different frames.
                const gap = card.closest('#app').getBoundingClientRect().bottom - r.bottom;
                data = {x: r.x, bottom: gap,
                    width: r.width, height: r.height, color, theme,
                    dialogDim: covered ? parseFloat(getComputedStyle(root).getPropertyValue('--ios-dialog-dim')) / 100 : null};
            }
        }
        root.toggleAttribute('data-ios-glass-composer', !!data);
        const key = JSON.stringify(data);
        if (lastComposer !== key) {
            lastComposer = key;
            bridge.postMessage({event: 'composer', data});
        }
    }

    // Only represent recognized settings forms. Retain the live elements for
    // actions so an item which disappears or becomes disabled cannot be invoked.
    const identities = new WeakMap();
    const pageID = crypto.randomUUID();
    let nextID = 0;
    const actions = new Map();
    function controlID(node) {
        if (!identities.has(node)) identities.set(node, pageID + '-' + ++nextID);
        const id = identities.get(node);
        actions.set(id, node);
        return id;
    }
    const label = node => node?.textContent.trim() || '';
    const buttonData = b => ({
        id: controlID(b), sourceID: b.id, label: b.title && b.matches('[role=option]') ? b.title :
            label(b) || b.getAttribute('aria-label') || b.title || '',
        kind: b.matches('a[href]') ? 'link' : b.matches('[role=switch]') ? 'toggle' : b.matches('[aria-haspopup=listbox]') ? 'picker' :
            b.hasAttribute('aria-pressed') ? 'segment' : 'button',
        selected: ['aria-selected','aria-checked','aria-pressed'].some(attr => b.getAttribute(attr) === 'true'),
        disabled: b.disabled === true, danger: b.matches('.danger,[data-variant="destructive"]')
    });
    let overview = false;
    let selectAccount = false;
    window.consoleSettingsOverview = () => {
        overview = true;
        selectAccount = true;
        scheduleUpdate();
    };
    document.addEventListener('close', event => {
        if (event.target.id === 'management-dialog' && !event.target.open) {
            overview = false;
            selectAccount = false;
            scheduleUpdate();
        }
    }, true);

    function archiveSettings(content, confirmation) {
        const input = content.querySelector('#archived-chats-filter');
        const empty = content.querySelector('.archived-chats-empty');
        return {
            summary: Array.from(content.querySelectorAll('.page-header .page-subtitle'), label),
            filter: input && {id: controlID(input), label: input.getAttribute('aria-label') || input.placeholder, value: input.value},
            empty: empty && label(empty),
            groups: Array.from(content.querySelectorAll('.form-section'), section => ({
                id: controlID(section), title: label(section.querySelector('.form-section-header h2')),
                rows: Array.from(section.querySelectorAll('.archived-chat-row'), row => {
                    const open = row.querySelector('button.archived-chat-open');
                    const badge = row.querySelector('[data-slot=badge]');
                    return {id: controlID(row), title: label(row.querySelector('.archived-chat-title')),
                        badge: badge && label(badge), open: open && buttonData(open),
                        actions: Array.from(row.querySelectorAll('.archived-chat-actions button'), buttonData)};
                })
            })),
            confirmation
        };
    }

    const authorizationLink = '#settings-panel-connectors .form-row-controls a.button[href][target="_blank"]';
    function settings() {
        const dialog = document.querySelector('#management-dialog[open]');
        if (!dialog) return null;
        const modal = document.querySelector('dialog[open]:not(#management-dialog)');
        let confirmation = null;
        if (modal) {
            if (modal.id !== 'delete-chat-dialog' || !modal.matches(':modal') ||
                !dialog.querySelector('#settings-tab-archived-chats[aria-selected=true]') ||
                document.querySelector('dialog[open]:not(#delete-chat-dialog,#management-dialog)')) return null;
            const title = modal.querySelector('[data-slot=dialog-title]');
            const message = modal.querySelector('[data-slot=dialog-header] + div');
            const cancel = modal.querySelector('[data-slot=dialog-footer] button.secondary');
            const confirm = modal.querySelector('[data-slot=dialog-footer] button.danger');
            if (!title || !message || !cancel || !confirm) return null;
            confirmation = {title: label(title), message: label(message), cancel: buttonData(cancel), confirm: buttonData(confirm)};
        }
        if (selectAccount) {
            selectAccount = false;
            // The account panel owns the live preference values, including pending changes.
            const account = dialog.querySelector('#settings-tab-account:enabled');
            if (account && account.getAttribute('aria-selected') !== 'true') account.click();
        }
        const tab = dialog.querySelector('.settings-tab[aria-selected="true"]');
        const panel = tab && document.getElementById(tab.getAttribute('aria-controls'));
        if (!panel || !panel.getClientRects().length || !dialog.contains(panel)) return null;
        const section = panel.querySelector('.form-section');
        const close = dialog.querySelector('[data-slot="dialog-close"]');
        if (!close) return null;
        const page = {
            overview, identity: accountIdentity(), title: label(tab), section: panel.id, close: controlID(close), theme: root.dataset.theme || 'system',
            sections: Array.from(dialog.querySelectorAll('.settings-tab'), buttonData)
        };
        const archive = panel.id === 'settings-panel-archived-chats' && panel.querySelector('.archived-chats-page');
        if (archive) {
            return {...page, hosted: false, actions: [], rows: [], alerts: [], picker: null,
                archive: archiveSettings(archive, confirmation)};
        }
        const connectors = panel.id === 'settings-panel-connectors';
        if ((!connectors && !['settings-panel-general','settings-panel-account','settings-panel-devices'].includes(panel.id)) ||
            !section || panel.querySelectorAll('.form-section').length !== 1 || panel.querySelector('input,textarea,select') ||
            Array.from(panel.querySelectorAll('a[href]')).some(a => !a.matches(authorizationLink))) {
            return {...page, hosted: true, canvas: consoleColorChannels(getComputedStyle(dialog).backgroundColor),
                actions: [], rows: [], alerts: [], picker: null};
        }
        const rows = Array.from(section.querySelectorAll('.form-row:not([hidden])'), row => {
            const controls = row.querySelector('.form-row-controls');
            const texts = Array.from(controls?.children || [])
                .filter(el => !el.matches('button,img,a') && !el.querySelector('button') &&
                    !(connectors && el.matches('.form-row-status')))
                .map(label).filter(Boolean);
            const img = controls?.querySelector('img.console-avatar');
            const src = img && URL.canParse(img.src) ? new URL(img.src) : null;
            return {
                id: controlID(row), title: label(row.querySelector('.form-row-label')),
                detail: label(row.querySelector('.form-row-description:not(.form-row-controls *)')),
                values: texts, avatar: src?.protocol === 'https:' && !src.username && !src.password ? src.href : null,
                statuses: connectors ? Array.from(controls?.querySelectorAll('.form-row-status') || [], el => ({
                    text: label(el), kind: el.matches('code') ? 'code' : el.matches('.danger') ? 'error' :
                        el.matches('.success') ? 'success' : 'status'
                })) : [],
                controls: Array.from(controls?.querySelectorAll('button:not([role=option]),a.button[href]') || [], buttonData)
            };
        });
        const trigger = panel.querySelector('button[aria-haspopup=listbox][aria-expanded=true]');
        const list = trigger && document.getElementById(trigger.getAttribute('aria-controls'));
        return {
            ...page, hosted: false, heading: connectors ? label(section.querySelector('.form-section-header h2')) : null,
            actions: Array.from(section.querySelectorAll('.form-section-actions button'), buttonData),
            rows, alerts: Array.from(section.querySelectorAll('[role=alert]')).filter(el => !el.closest('.form-row')).map(label),
            picker: list ? {title: trigger.getAttribute('aria-label') || label(trigger), close: controlID(trigger),
                options: Array.from(list.querySelectorAll('button[role=option]'), buttonData)} : null
        };
    }
    window.consoleSettingsAction = id => {
        const node = actions.get(id);
        if (!node?.isConnected || node.disabled ||
            !(node instanceof HTMLButtonElement || (node.matches(authorizationLink) && ['https:', 'http:'].includes(node.protocol))) ||
            (!node.getClientRects().length && !node.matches('.settings-tab,[data-slot="dialog-close"]'))) return false;
        const modal = document.querySelector('dialog[open]:not(#management-dialog)');
        if (modal ? modal.id !== 'delete-chat-dialog' || !modal.contains(node) || !modal.matches(':modal') :
            !node.closest('#management-dialog[open]')) return false;
        if (node.matches('.settings-tab')) overview = false;
        node.click();
        scheduleUpdate();
        return true;
    };

    window.consoleArchiveFilter = (id, value) => {
        const input = actions.get(id);
        if (typeof value !== 'string' || !input?.matches('#settings-panel-archived-chats input#archived-chats-filter') ||
            !input.closest('#management-dialog[open]') || !input.getClientRects().length ||
            document.querySelector('dialog[open]:not(#management-dialog)')) return false;
        input.value = value;
        input.dispatchEvent(new Event('input', {bubbles: true}));
        scheduleUpdate();
        return true;
    };

    function skillsDialog() {
        if (!mobile.nativeMenu || document.querySelector('dialog[open]:not(#management-dialog, #skill-detail-dialog)')) return null;
        const detail = document.querySelector('#skill-detail-dialog:modal');
        if (detail) return detail;
        const list = document.querySelector('#management-dialog:modal');
        return list?.querySelector('.skills-page')?.getClientRects().length ? list : null;
    }

    function skillsBar(dialog) {
        if (!dialog) return null;
        const close = dialog.querySelector('[data-slot="dialog-close"]');
        const title = label(dialog.querySelector('[data-slot="dialog-title"]'));
        if (!close || !title) return null;
        const detail = dialog.id === 'skill-detail-dialog';
        const refresh = detail ? null : dialog.querySelector('.skills-refresh');
        const tabs = Array.from(dialog.querySelectorAll('.skills-toolbar .skills-tab'));
        if (!detail && (!tabs.some(tab => tab.getAttribute('aria-selected') === 'true') || tabs.some(tab => tab.disabled))) return null;
        return {title, detail, theme: root.dataset.theme || 'system', close: buttonData(close),
            refresh: refresh && buttonData(refresh), tabs: tabs.map(tab => ({
                ...buttonData(tab), label: Array.from(tab.children, label).filter(Boolean).join(' ') || label(tab)
            }))};
    }
    window.consoleSkillsAction = id => {
        const node = actions.get(id);
        const dialog = skillsDialog();
        if (!dialog || !node?.isConnected || node.disabled || !dialog.contains(node) ||
            !node.matches('[data-slot="dialog-close"], .skills-refresh, .skills-toolbar .skills-tab')) return false;
        node.click();
        scheduleUpdate();
        return true;
    };
    return () => {
        updateComposer();
        hostedGlass?.();
        actions.clear();
        const dialog = skillsDialog();
        const skills = skillsBar(dialog);
        const page = skills ? null : settings();
        let mode = null;
        if (skills) mode = skills.detail ? 'detail' : 'list';
        if (page) mode = page.hosted && !page.overview ? 'toolbar' : 'settings';
        const message = {event: 'panel', mode, data: skills || page};
        const key = JSON.stringify(message);
        if (key === lastPanel) return;
        lastPanel = key;
        if (skills) root.dataset.iosSkillsBar = mode;
        else delete root.dataset.iosSkillsBar;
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
    };
}

// A Cloud draft stays in the hosted composer until admission. Project the
// locked submission into the transcript without writing to the editor or
// sending a second request. The hosted transcript owns the final bubble.
function installOutgoingPreview() {
    const sendLabels = ['Send', '发送', '傳送', 'Enviar', '送信'];
    function lastUser(stream) {
        const rows = stream.querySelectorAll(':scope > .msg.user');
        return rows.item(rows.length - 1);
    }
    let pending;
    const observer = new MutationObserver(update);

    function clear() {
        observer.disconnect();
        if (!pending) return;
        clearTimeout(pending.unlockCheck);
        pending.stream.removeAttribute('data-ios-outgoing');
        pending.card.removeAttribute('data-ios-sending');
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
            // The first send promotes the local draft to a real Cloud session.
            if (!pending.session.startsWith('draft:') || location.pathname !== '/cloud/session/' + session ||
                editor.value !== pending.text || !send?.disabled) return clear();
            pending.session = session;
        }
        const last = lastUser(stream);
        if (last && (last.id || last) !== pending.previous) {
            if (pending.stream.hasAttribute('data-ios-outgoing')) last.setAttribute('data-ios-admitted', '');
            return clear();
        }
        // The run may start and clear the draft before its history arrives.
        // Keep the bubble through that gap. A refusal re-enables the draft.
        if (card.querySelector('#stop') && !editor.value) pending.admitted = true;
        if (send?.disabled || pending.admitted) pending.locked = true;
        else if (pending.locked || !send || editor.value !== pending.text) return clear();
        if (document.querySelector('main .notice.error')) return clear();
        if (pending.stream !== stream) pending.stream.removeAttribute('data-ios-outgoing');
        if (pending.card !== card) pending.card.removeAttribute('data-ios-sending');
        pending.stream = stream;
        pending.card = card;
        if (!stream.hasAttribute('data-ios-outgoing')) {
            stream.dataset.iosOutgoing = pending.label;
            if (document.activeElement === editor) editor.blur();
            transcript.scrollTop = transcript.scrollHeight;
        }
        card.toggleAttribute('data-ios-sending', !pending.admitted && editor.value === pending.text);
    }

    function submitted(card, event) {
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
        pending = {stream, card, session: transcript.dataset.transcriptSession, previous: last?.id || last,
            text: editor.value, label, locked: false};
        // The hosted renderer schedules its disabled state after the input
        // event. Withdraw an unhandled gesture; an actual send has no timeout.
        pending.unlockCheck = setTimeout(() => { if (!pending?.locked) clear(); }, 1000);
        observer.observe(document.getElementById('app'), {subtree: true, childList: true,
            attributes: true, attributeFilter: ['disabled', 'data-transcript-session']});
        // Let the hosted handler accept the action first, including Enter/IME.
        requestAnimationFrame(update);
    }
    document.addEventListener('click', event => {
        if (event.target.closest?.('aside button, aside a')) clear();
        const send = event.target.closest?.('.composer-actions #send:enabled');
        if (send) submitted(send.closest('.composer-inner'), event);
    }, true);
    document.addEventListener('keydown', event => {
        if (event.key === 'Enter' && !event.shiftKey && !event.isComposing && event.keyCode !== 229 &&
            event.target.matches?.('.composer-inner #task')) submitted(event.target.closest('.composer-inner'), event);
    }, true);
    window.addEventListener('popstate', clear);
    window.addEventListener('pagehide', clear);
}

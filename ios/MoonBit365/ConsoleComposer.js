// Installed in the trusted console's isolated client world. The shared
// composer still owns drafts, shortcuts, attachments and turn admission.
function installConsoleComposer(bridge, schedule) {
    const root = document.documentElement;
    root.setAttribute('data-ios-composer-host', '');
    const selector = '.app.sidebar-collapsed > .content:not(.panel-open) > main > .composer ' +
        '.composer-inner .composer-input > textarea#task[data-draft-owner]';
    const buttons = {attach: '#composer-attach', send: '#send', stop: '#stop', goal: '#goal-set'};
    const label = element => element.getAttribute('aria-label') || element.title || element.textContent.trim();
    const selections = new Map();
    let card, editor, owner, path, token, revision = 0, last;

    function currentEditor(input = document.querySelector(selector)) {
        if (document.querySelector('dialog[open]')) return null;
        const section = input?.closest('.composer');
        return section?.getClientRects().length && getComputedStyle(section).visibility === 'visible' ? input : null;
    }

    function update() {
        const mounted = document.querySelector(selector);
        const nextCard = mounted?.closest('.composer-inner');
        if (card !== nextCard) {
            card?.removeAttribute('data-ios-native-draft');
            card = nextCard;
            card?.setAttribute('data-ios-native-draft', '');
        }
        if (mounted !== editor || mounted?.dataset.draftOwner !== owner || path !== location.pathname) {
            editor = mounted;
            owner = editor?.dataset.draftOwner;
            path = location.pathname;
            token = editor ? crypto.randomUUID() : null;
            revision = 0;
            selections.clear();
            if (editor?.hasAttribute('data-draft-value')) editor.value = editor.dataset.draftValue;
        }
        let data = null;
        if (editor) {
            const actions = Object.entries(buttons).flatMap(([id, selector]) => {
                const button = card.querySelector(selector);
                return button ? [{id, label: label(button), enabled: !button.disabled}] : [];
            });
            const attachments = actions.some(action => action.id === 'attach') && editor.dataset.attachmentAccept
                ? {accept: editor.dataset.attachmentAccept, maxBytes: Number(editor.dataset.attachmentByteLimit)} : null;
            data = {token, revision, attachments, text: editor.value, placeholder: editor.placeholder, covered: !currentEditor(editor),
                disabled: editor.disabled || editor.readOnly, sending: card.hasAttribute('data-ios-sending'),
                completion: !!card.querySelector('.completion-menu'), history: editor.dataset.draftHistory === 'true',
                prediction: editor.dataset.draftPrediction === 'true', goal: owner.startsWith('goal:'), actions};
        }
        const key = JSON.stringify(data);
        if (key !== last) {
            last = key;
            bridge.postMessage({event: 'composer', data});
        }
    }

    document.addEventListener('composer-reveal-end', event => {
        if (event.target !== currentEditor()) return;
        update();
        bridge.postMessage({event: 'composerFocus', token});
    });

    window.consoleComposerAction = (source, action, args) => {
        // Rabbita can reuse the same textarea across routes and goal editing.
        // Check the live owner even before the next observer callback.
        if (!editor || token !== source || path !== location.pathname || editor !== document.querySelector(selector) ||
            editor.dataset.draftOwner !== owner) return false;
        if (action === 'discardFiles') return selections.delete(args.batch);
        const picking = action === 'pickFile';
        if (action === 'edit') {
            // The last keystroke can reach WebKit after a dialog covers the same draft.
            if (args.revision <= revision) return false;
            revision = args.revision;
            if (!editor.disabled && !editor.readOnly) {
                editor.value = args.text;
                editor.setSelectionRange(args.start, args.end);
                editor.dispatchEvent(new InputEvent('input', {bubbles: true, isComposing: args.composing}));
            }
        } else if (action === 'paste' || picking) {
            if (!card.querySelector(buttons.attach + ':enabled')) {
                if (picking) selections.delete(args.batch);
                return false;
            }
            const files = (picking && selections.get(args.batch)) || new DataTransfer();
            const item = picking ? args.file : args;
            const bytes = Uint8Array.fromBase64 ? Uint8Array.fromBase64(item.base64) : Uint8Array.from(atob(item.base64), ch => ch.charCodeAt(0));
            files.items.add(new File([bytes], item.name, {type: item.type}));
            // Transfer one file at a time but submit the entire selection together.
            if (picking && !args.last) { selections.set(args.batch, files); return true; }
            if (picking) selections.delete(args.batch);
            editor.dispatchEvent(new ClipboardEvent('paste', {bubbles: true, cancelable: true, clipboardData: files}));
            // Hand the send button back after the shared renderer has applied
            // its attachment-read state, including a disabled submit action.
            return new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => { update(); resolve(true); })));
        } else if (!currentEditor(editor)) {
            return false;
        } else if (action === 'key') {
            if (editor.disabled || editor.readOnly || args.text !== editor.value) return false;
            editor.setSelectionRange(args.start, args.end);
            editor.dispatchEvent(new KeyboardEvent('keydown', {key: args.key, bubbles: true, cancelable: true}));
        } else {
            const button = action !== 'attach' && Object.hasOwn(buttons, action) && card.querySelector(buttons[action]);
            if (!button || button.disabled || label(button) !== args.label || args.text !== editor.value) return false;
            button.click();
        }
        schedule();
        return true;
    };
    return update;
}

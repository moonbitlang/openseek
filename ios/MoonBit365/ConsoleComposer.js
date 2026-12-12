// Installed at document start in the page world. The composer supplies its live
// actions and state. UIKit owns selection, marked text, undo and keyboard focus.
(() => {
    const channel = window.webkit?.messageHandlers?.consoleComposerV1;
    if (window !== window.top || location.origin !== 'https://moonbit365.com' || !channel) return;
    let current, pending, last, presentationCovered;
    const files = new Map();
    const covered = () => presentationCovered ?? !!document.querySelector('dialog[open]');
    function setCovered(value) {
        if (typeof value !== 'boolean' || presentationCovered === value) return;
        presentationCovered = value;
        publish();
    }
    const owns = token => !!current && current.token === token && current.path === location.pathname;

    function publish() {
        const modal = covered();
        if (last && last.state === current?.state && last.ack === current?.ack &&
            last.token === current?.token && last.modal === modal) return;
        last = {state: current?.state, ack: current?.ack, token: current?.token, modal};
        const data = current ? {...current.state, token: current.token, revision: current.ack, covered: modal} : null;
        channel.postMessage({event: 'state', data});
    }
    function finishEdit(accepted) {
        if (!pending) return;
        if (accepted) current.ack = current.revision;
        pending.resolve(accepted);
        pending = null;
    }
    function hide() {
        finishEdit(false);
        files.clear();
        current = null;
        publish();
    }
    function modalChanged(event) {
        if (current && presentationCovered === undefined && event.target instanceof HTMLDialogElement) publish();
    }
    function present(owner, json, commands) {
        if (!current && presentationCovered === undefined) {
            document.addEventListener('toggle', modalChanged, true);
            document.addEventListener('close', modalChanged, true);
        }
        if (!current || current.owner !== owner || current.path !== location.pathname) {
            finishEdit(false);
            files.clear();
            current = {owner, path: location.pathname, token: crypto.randomUUID(), revision: 0, ack: 0};
        }
        current.commands = commands;
        if (current.json !== json) {
            current.json = json;
            current.state = JSON.parse(json);
        }
        publish();
    }
    function edit(token, args) {
        if (args.revision <= current.revision) return false;
        finishEdit(false);
        current.revision = args.revision;
        if (current.state.disabled) {
            current.ack = current.revision;
            publish();
            return false;
        }
        // A tap or Return can arrive before the renderer consumes this edit.
        // Only its own render may acknowledge the revision back to UIKit.
        let resolve;
        const ready = new Promise(done => { resolve = done; });
        pending = {text: args.text, ready, resolve};
        current.commands.edit(args.text, () => {
            if (owns(token) && current.revision === args.revision) {
                finishEdit(true);
                publish();
            }
        });
        return true;
    }
    async function perform(token, action, args) {
        if (!owns(token)) return false;
        if (action === 'edit') return edit(token, args);
        if (action === 'discardFiles') return files.delete(args.batch);
        if (action === 'paste' || action === 'pickFile') {
            if (!current.state.attachments) { files.delete(args.batch); return false; }
            const item = action === 'paste' ? args : args.file;
            const bytes = Uint8Array.fromBase64 ? Uint8Array.fromBase64(item.base64) :
                Uint8Array.from(atob(item.base64), ch => ch.charCodeAt(0));
            const batch = files.get(args.batch) || [];
            batch.push(new File([bytes], item.name, {type: item.type}));
            if (action === 'pickFile' && !args.last) { files.set(args.batch, batch); return true; }
            files.delete(args.batch);
            return new Promise(resolve => current.commands.attach(batch, resolve));
        }
        if (covered()) return false;
        // A UIKit action carries the committed text even when its edit event is still in flight.
        if (args.revision > current.revision && !edit(token, args)) return false;
        if (pending && (args.text !== pending.text || !await pending.ready)) return false;
        if (!owns(token) || args.revision !== current.revision || covered() || current.state.text !== args.text) return false;
        if (action === 'key') return !current.state.disabled && current.commands.key(args.key);
        return current.state.actions.some(item => item.id === action && item.intent === args.intent && item.enabled)
            && current.commands.activate(args.intent);
    }
    function focus() {
        if (!current || covered() || current.state.disabled) return false;
        channel.postMessage({event: 'focus', token: current.token});
        return true;
    }
    window.consoleComposerV1 = {present, hide, perform, focus, setCovered};
})();

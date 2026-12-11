import UIKit
import WebKit
import XCTest
@testable import MoonBit365

@MainActor final class GlassSurfacesTests: XCTestCase {
    @available(iOS 26.0, *)
    func testFloatingControlsAndTransferForms() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let name = "glass.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let controller = ConsoleController(websiteDataStore: .nonPersistent(), pageDefaults: defaults)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        defer { window.isHidden = true; previous?.makeKey(); defaults.removePersistentDomain(forName: name) }
        let shell = controller.conversationView
        let web = try XCTUnwrap(shell.subviews.compactMap { $0 as? WKWebView }.first)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in shell.accessibilityElementsHidden }, object: nil)
        await fulfillment(of: [ready], timeout: 10)
        controller.loadLocalHTML("""
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>
            :root {color-scheme:light dark;--color-bg-canvas:Canvas;--color-bg-surface:Canvas;--color-text-primary:CanvasText;--color-text-muted:GrayText;font-size:15px}
            :root[data-theme=dark] {color-scheme:dark} :root[data-theme=light] {color-scheme:light}
            html,body,#app,.content {margin:0;height:100%} .content {background:repeating-linear-gradient(40deg,#9cd6ee 0 36px,#e3c7a3 36px 72px)}
            #jump-anchor {position:absolute;left:45%;bottom:15%;width:44px;height:44px} .editor-tabsbar,.codex-topbar {height:46px}
            .editor {display:none} .panel-open .editor {display:block;position:absolute;inset:0}
            dialog {width:70%;padding:22px} input {max-width:90%}
            </style></head><body><div id="app" class="app sidebar-collapsed"><button class="sidebar-toggle" id="native-sidebar-toggle">Menu</button>
            \(sidebarFixtureHTML)
            <div class="content" data-native-chat-header data-native-chat-layout><main><div class="topbar codex-topbar"><h1>Hello</h1><span>Connected</span></div>
            <div id="transcript" class="transcript">
            <span id="jump-anchor" data-native-transcript-jump="previous-chat"></span></div></main>
            <section class="editor"><div class="editor-tabsbar"><button onclick="this.textContent='Opened'">Files</button></div></section>
            </div><dialog id="session-import-dialog"><h2>Import conversation</h2><div class="session-import-actions">
            <input style="font-size:var(--rui-control-font-size,1rem)" placeholder="Share link">
            <button onclick="this.closest('dialog').close()">Done</button></div></dialog>
            <dialog id="conversation-export-dialog"><button onclick="this.closest('dialog').close()">Export</button></dialog>
            </div><script>
            const transcriptChannel = window.webkit.messageHandlers.consoleTranscriptV1;
            window.consoleTranscriptV1 = { jumpToLatest(token) {
                window.receivedJump = token;
                document.getElementById('jump-anchor').remove();
                transcriptChannel.postMessage(null);
                return true;
            }};
            transcriptChannel.postMessage({token: 'current-chat', label: 'Jump to latest'});
            </script></body></html>
            """, at: Console.origin.appending(path: "device/test/codex/thread/hello"))
        func waitFor(_ expression: String, file: StaticString = #filePath, line: UInt = #line) async throws {
            let until = ContinuousClock.now + .seconds(6)
            while ContinuousClock.now < until {
                if (try? await web.evaluateJavaScript(expression)) as? Bool == true { return }
                try await Task.sleep(for: .milliseconds(40))
            }
            let state = try? await web.evaluateJavaScript("JSON.stringify({glass:document.documentElement.dataset.iosTransferGlass, dialog:document.querySelector('dialog:modal')?.id, width:visualViewport.width, layout:document.documentElement.clientWidth, offset:[visualViewport.offsetLeft,visualViewport.offsetTop],opaque:document.documentElement.hasAttribute('data-ios-opaque')})")
            XCTFail("Timed out waiting for \(expression), state \(String(describing: state))", file: file, line: line)
        }
        func capture(_ title: String) {
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            let item = XCTAttachment(image: image)
            item.name = title
            item.lifetime = .keepAlways
            add(item)
        }
        try await waitFor("!!document.querySelector('#jump-anchor[data-ios-jump]')")
        let native = try XCTUnwrap(shell.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "conversation.jumpLatest" })
        let offered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in native.accessibilityLabel == "Jump to latest" }, object: nil)
        await fulfillment(of: [offered], timeout: 6)
        XCTAssertTrue(native.isHidden, "The new action must wait for its own placement")
        _ = try await web.evaluateJavaScript("document.getElementById('jump-anchor').dataset.nativeTranscriptJump = 'current-chat'")
        let positioned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !native.isHidden }, object: nil)
        await fulfillment(of: [positioned], timeout: 6)
        try await waitFor("getComputedStyle(document.querySelector('.codex-topbar')).visibility === 'hidden'")
        let menu = try XCTUnwrap(shell.subviews.compactMap { $0 as? ConsoleMenuButton }.first)
        XCTAssertFalse(menu.isHidden)
        XCTAssertFalse(shell.subviews.contains { $0.accessibilityIdentifier == "codex.toolbar.glass" && !$0.isHidden })
        let reduced = UIAccessibility.isReduceTransparencyEnabled || window.traitCollection.accessibilityContrast == .high
        // WebKit may cover the button before UIKit receives the next placement.
        _ = try await web.evaluateJavaScript("""
            const cover = document.createElement('div');
            cover.style.cssText = 'position:fixed;inset:0;z-index:1000';
            document.body.append(cover);
            """)
        native.sendActions(for: .primaryActionTriggered)
        let blocked = try await web.evaluateJavaScript("window.receivedJump === undefined")
        XCTAssertEqual(blocked as? Bool, true)
        _ = try await web.evaluateJavaScript("cover.remove()")
        try await waitFor("!!document.querySelector('#jump-anchor[data-ios-jump]')")
        native.sendActions(for: .primaryActionTriggered)
        try await waitFor("window.receivedJump === 'current-chat'")
        _ = try await web.evaluateJavaScript("""
            document.querySelector('.content').classList.add('panel-open');
            document.querySelector('.content').removeAttribute('data-native-chat-layout');
            """)
        if !reduced {
            try await waitFor("document.documentElement.hasAttribute('data-ios-file-glass')")
            let toolbar = try XCTUnwrap(shell.subviews.compactMap { $0 as? UIVisualEffectView }.first { $0.accessibilityIdentifier == "files.toolbar.glass" })
            XCTAssertTrue(toolbar.effect is UIGlassEffect)
            XCTAssertFalse(toolbar.isHidden)
            try await waitFor("getComputedStyle(document.querySelector('.editor-tabsbar')).backgroundColor === 'rgba(0, 0, 0, 0)'")
            // Files can be open beside a read-only chat with no composer to supply its canvas.
            for (theme, style) in [("dark", UIUserInterfaceStyle.dark), ("light", .light), ("system", .unspecified)] {
                _ = try await web.evaluateJavaScript("document.documentElement.dataset.theme = '\(theme)'")
                let traits = style == .unspecified ? window.traitCollection : UITraitCollection(userInterfaceStyle: style)
                let expected = UIColor.systemBackground.resolvedColor(with: traits)
                let themed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    toolbar.overrideUserInterfaceStyle == style &&
                        shell.backgroundColor?.resolvedColor(with: shell.traitCollection) == expected
                }, object: nil)
                await fulfillment(of: [themed], timeout: 5)
            }
            window.traitOverrides.accessibilityContrast = .high
            try await waitFor("!document.documentElement.hasAttribute('data-ios-file-glass') && getComputedStyle(document.querySelector('.editor-tabsbar')).backdropFilter === 'none'")
            window.traitOverrides.remove(UITraitAccessibilityContrast.self)
            try await waitFor("document.documentElement.hasAttribute('data-ios-file-glass')")
        }
        _ = try await web.evaluateJavaScript("""
            const form = document.querySelector('#session-import-dialog');
            window.hiddenFormFrames = 0;
            function sampleForm() {
                if (!form.open) return;
                if (getComputedStyle(form).opacity === '0' || getComputedStyle(form, '::backdrop').opacity === '0') {
                    window.hiddenFormFrames++;
                }
                requestAnimationFrame(sampleForm);
            }
            document.querySelector('.editor-tabsbar button').click();
            document.querySelector('.content').classList.remove('panel-open');
            document.querySelector('.content').setAttribute('data-native-chat-layout', '');
            form.showModal();
            sampleForm();
            """)
        try await waitFor("document.querySelector('.editor-tabsbar button').textContent === 'Opened'")
        if !reduced {
            try await waitFor("document.documentElement.dataset.iosTransferGlass === 'shown'")
            let glass = try XCTUnwrap(shell.subviews.flatMap(\.subviews).compactMap { $0 as? UIVisualEffectView }.first { $0.accessibilityIdentifier == "transfer.glass" })
            XCTAssertTrue(glass.effect is UIGlassEffect)
            XCTAssertFalse(try XCTUnwrap(glass.superview).isHidden)
            try await waitFor("getComputedStyle(document.querySelector('dialog:modal')).backgroundColor === 'rgba(0, 0, 0, 0)'")
        } else {
            try await waitFor("getComputedStyle(document.querySelector('dialog:modal')).backdropFilter === 'none' && !document.documentElement.hasAttribute('data-ios-transfer-glass')")
        }
        _ = try await web.callAsyncJavaScript("await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))", arguments: [:], in: nil, contentWorld: .page)
        capture("Import conversation")
        if !reduced {
            // Contrast changes interrupt the native material without dismissing the form.
            window.traitOverrides.accessibilityContrast = .high
            try await waitFor("form.open && !document.documentElement.hasAttribute('data-ios-transfer-glass')")
            window.traitOverrides.remove(UITraitAccessibilityContrast.self)
            try await waitFor("form.open && document.documentElement.dataset.iosTransferGlass === 'shown'")
        }
        let hiddenFrames = try await web.evaluateJavaScript("window.hiddenFormFrames")
        XCTAssertEqual(hiddenFrames as? Int, 0, "The visible form and scrim must survive the material handoff on every frame")
        _ = try await web.evaluateJavaScript("const link=document.querySelector('dialog:modal input'); link.focus(); link.value='local test'; true")
        try await waitFor("document.activeElement === link && parseFloat(getComputedStyle(link).fontSize) >= 16 && Math.abs(visualViewport.scale-1)<0.01")
        _ = try await web.evaluateJavaScript("document.querySelector('dialog:modal button').click()")
        try await waitFor("!document.querySelector('dialog:modal') && !document.documentElement.hasAttribute('data-ios-transfer-glass')")
        _ = try await web.evaluateJavaScript("document.documentElement.setAttribute('data-ios-opaque',''); document.querySelector('#conversation-export-dialog').showModal()")
        try await waitFor("getComputedStyle(document.querySelector('dialog:modal')).backdropFilter === 'none' && !document.documentElement.hasAttribute('data-ios-transfer-glass')")
        capture("Opaque export")
        _ = try await web.evaluateJavaScript("document.querySelector('dialog:modal button').click()")
        try await waitFor("!document.querySelector('dialog:modal')")
    }
}

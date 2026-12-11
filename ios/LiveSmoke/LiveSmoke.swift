import XCTest

final class LiveSmoke: XCTestCase {
    @MainActor func testChatKeyboardKeepsHeaderAndRestoresComposer() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.moonbit.moonbit365")
        app.launch()
        let editor = app.textViews["composer.editor"]
        let login = app.buttons["welcome.github"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in editor.exists || login.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 100), .completed)
        if login.exists { throw XCTSkip("The keyboard scenario needs a signed-in chat.") }
        let header = app.buttons["navigation.open"]
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        func draftText() throws -> String {
            let field = try editor.snapshot()
            let value = field.value as? String ?? ""
            return value == field.placeholderValue ? "" : value
        }
        let draft = try draftText()
        for _ in 0..<3 {
            editor.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            let tutorial = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Speed up your typing")).firstMatch
            if tutorial.exists { app.buttons["Continue"].tap() }
            XCTAssertTrue(header.isHittable)
            let done = app.buttons["composer.dismissKeyboard"]
            XCTAssertTrue(done.isHittable)
            keepScreenshot(app, name: "Keyboard open")
            done.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            XCTAssertTrue(header.isHittable)
            XCTAssertTrue(editor.isHittable)
            XCTAssertEqual(try draftText(), draft)
        }
        keepScreenshot(app, name: "Keyboard dismissed")
    }

    @MainActor func testZoomedConversationActions() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.moonbit.moonbit365")
        app.launch()
        let navigation = app.buttons["navigation.open"]
        let login = app.buttons["welcome.github"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in navigation.exists || login.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 100), .completed)
        if login.exists { throw XCTSkip("Use a signed-in account with a recent conversation.") }
        openSidebar(app, navigation: navigation)
        let chat = app.buttons.matching(identifier: "navigation.recentChat").firstMatch
        guard chat.waitForExistence(timeout: 8) else { throw XCTSkip("The drawer has no recent conversation.") }
        chat.tap()
        XCTAssertTrue(app.buttons["navigation.close"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(navigation.waitForExistence(timeout: 10))
        app.webViews.firstMatch.pinch(withScale: 1.8, velocity: 2)
        XCTAssertTrue(navigation.isHittable)
        navigation.press(forDuration: 0.8)
        let export = app.buttons.matching(NSPredicate(format: "label IN %@", ["Export", "Export conversation", "导出", "导出对话"])).firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        keepScreenshot(app, name: "Conversation actions")
        export.tap()
        let dismiss = app.webViews.buttons.matching(NSPredicate(format: "label IN %@",
            ["Close export dialog", "关闭导出对话框", "Close", "关闭"])).firstMatch
        XCTAssertTrue(dismiss.waitForExistence(timeout: 5))
        app.webViews.firstMatch.pinch(withScale: 0.5, velocity: -2)
        dismiss.tap()
        XCTAssertTrue(navigation.waitForExistence(timeout: 5))
        navigation.press(forDuration: 0.8)
        let showPanel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Show panel", "显示面板"])).firstMatch
        XCTAssertTrue(showPanel.waitForExistence(timeout: 5))
        showPanel.tap()
        let hidePanel = app.webViews.buttons.matching(NSPredicate(format: "label IN %@", ["Hide panel", "隐藏面板"])).firstMatch
        XCTAssertTrue(hidePanel.waitForExistence(timeout: 5))
        hidePanel.tap()
        XCTAssertTrue(hidePanel.waitForNonExistence(timeout: 5))
        XCTAssertTrue(navigation.isHittable)
    }

    @MainActor func testPackagedConsoleEntry() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.moonbit.moonbit365")
        app.launch()
        let login = app.buttons["welcome.github"]
        let navigation = app.buttons["navigation.open"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            login.exists || navigation.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 100), .completed)
        if login.exists {
            verifySignIn(app)
        } else {
            verifyNavigation(app, navigation: navigation)
        }
    }

    @MainActor private func verifySignIn(_ app: XCUIApplication) {
        keepScreenshot(app, name: "Welcome")
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for login in [app.buttons["welcome.email"], app.buttons["welcome.github"]] {
            XCTAssertTrue(login.exists)
            login.tap()
            let alert = system.alerts.firstMatch.waitForExistence(timeout: 6) ? system.alerts.firstMatch : app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 10), "Expected a system authentication prompt")
            XCTAssertTrue(alert.label.localizedCaseInsensitiveContains("moonbit365.com"), alert.label)
            let cancel = alert.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "取消"])).firstMatch
            XCTAssertTrue(cancel.exists); cancel.tap()
            XCTAssertTrue(login.waitForExistence(timeout: 50))
        }
    }

    @MainActor private func openSidebar(_ app: XCUIApplication, navigation: XCUIElement) {
        navigation.tap()
        let sidebar = app.buttons["workspaces.sidebar"]
        if sidebar.exists { sidebar.tap() }
        XCTAssertTrue(app.buttons["navigation.close"].waitForExistence(timeout: 5))
    }

    @MainActor private func verifySidebarGesture(_ app: XCUIApplication) {
        let close = app.buttons["navigation.close"]
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.006, dy: 0.46))
        let inside = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.46))
        edge.press(forDuration: 0.08, thenDragTo: inside)
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        inside.press(forDuration: 0.08, thenDragTo: edge)
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    }

    @MainActor func testRemoteWorkspaceBrowser() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.moonbit.seekmoon.ios.prototype")
        app.launch()
        let navigation = app.buttons["navigation.open"]
        let login = app.buttons["welcome.github"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in navigation.exists || login.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 100), .completed)
        if login.exists { throw XCTSkip("The remote workspace catalog needs a signed-in account.") }
        navigation.tap()
        let workspaces = app.buttons["navigation.workspaces"]
        if workspaces.exists { workspaces.tap() }
        let all = app.buttons["workspaces.all"]
        let close = app.buttons["workspaces.close"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        XCTAssertTrue(all.isSelected)
        XCTAssertFalse(app.buttons["navigation.newCloud"].exists)
        XCTAssertGreaterThan(close.frame.midX, app.frame.width * 0.85)
        let devices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "workspaces.device."))
        if devices.firstMatch.waitForExistence(timeout: 5) {
            let device = devices.firstMatch
            device.tap()
            XCTAssertTrue(device.isSelected)
            XCTAssertFalse(all.isSelected)
            let loading = app.descendants(matching: .any).matching(identifier: "workspaces.loadingProjects").firstMatch
            XCTAssertTrue(loading.waitForNonExistence(timeout: 40))
            if let status = device.value as? String, ["Incompatible version", "版本不兼容"].contains(status) {
                XCTAssertTrue(app.staticTexts[status].exists)
                XCTAssertFalse(app.buttons["workspaces.project"].exists)
                XCTAssertFalse(app.staticTexts["No projects on this computer."].exists)
                XCTAssertFalse(app.staticTexts["这台电脑还没有项目。"].exists)
            }
            keepScreenshot(app, name: "Remote device filter")
            let list = app.scrollViews["workspaces.list"]
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20))
            let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            start.press(forDuration: 0.1, thenDragTo: end)
            keepScreenshot(app, name: "Pull to refresh workspaces")
            XCTAssertTrue(loading.waitForNonExistence(timeout: 40))
            XCTAssertTrue(device.isSelected)
            all.tap()
        }
        keepScreenshot(app, name: "Remote workspaces")
        let projects = app.buttons.matching(identifier: "workspaces.project").allElementsBoundByIndex
        if let project = projects.first(where: { ["Expanded", "已展开"].contains($0.value as? String ?? "") }) {
            let count = app.buttons.matching(identifier: "workspaces.chat").count
            project.tap()
            XCTAssertLessThan(app.buttons.matching(identifier: "workspaces.chat").count, count)
            project.tap()
            XCTAssertEqual(app.buttons.matching(identifier: "workspaces.chat").count, count)
        }
        let current = app.buttons.matching(identifier: "workspaces.chat").matching(NSPredicate(format: "selected == true")).firstMatch
        if current.exists {
            current.tap()
            XCTAssertTrue(navigation.waitForExistence(timeout: 6))
            navigation.tap()
            XCTAssertTrue(all.waitForExistence(timeout: 5))
        }
        app.buttons["workspaces.sidebar"].tap()
        XCTAssertTrue(workspaces.waitForExistence(timeout: 5))
        workspaces.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(navigation.waitForExistence(timeout: 5))
        verifySidebarGesture(app)
    }

    @MainActor private func verifyNavigation(_ app: XCUIApplication, navigation: XCUIElement) {
        let close = app.buttons["navigation.close"]
        let newChat = app.buttons["navigation.newCloud"]
        keepScreenshot(app, name: "Chat menu")
        let editor = app.textViews["composer.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        let attach = app.buttons["composer.attach"]
        if attach.exists {
            attach.tap()
            let choice = app.buttons.matching(NSPredicate(format: "label IN %@",
                ["Photo Library", "Choose File", "Choose Files", "照片图库", "照片图书馆", "选取文件", "选择文件"])).firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 6))
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.30)).tap()
            XCTAssertTrue(choice.waitForNonExistence(timeout: 5))
        }
        editor.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        keepScreenshot(app, name: "Composer with keyboard")
        openSidebar(app, navigation: navigation)
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        XCTAssertTrue(newChat.exists)
        XCTAssertFalse(app.buttons["navigation.manage"].exists)
        let search = app.buttons["navigation.openSearch"]
        XCTAssertGreaterThan(close.frame.minX, search.frame.maxX)
        keepScreenshot(app, name: "Left sidebar")
        let importChat = app.buttons["navigation.importCloud"]
        let workspaces = app.buttons["navigation.workspaces"]
        XCTAssertTrue(importChat.isEnabled)
        XCTAssertLessThan(importChat.frame.midY, workspaces.frame.midY)
        XCTAssertGreaterThan(newChat.frame.midY, workspaces.frame.midY)
        importChat.tap()
        let json = app.webViews.buttons.matching(NSPredicate(format: "label IN %@", ["Import JSON file", "导入 JSON 文件"])).firstMatch
        let link = app.webViews.textFields.firstMatch
        XCTAssertTrue(json.waitForExistence(timeout: 6))
        XCTAssertTrue(link.isHittable)
        XCTAssertFalse(navigation.isHittable)
        keepScreenshot(app, name: "Cloud import")
        link.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(link.isHittable)
        XCTAssertLessThanOrEqual(link.frame.maxY, app.keyboards.firstMatch.frame.minY)
        keepScreenshot(app, name: "Cloud link keyboard")
        let closeImport = app.webViews.buttons.matching(NSPredicate(format: "label IN %@",
            ["Close imported history", "关闭导入历史", "Close", "关闭"])).firstMatch
        closeImport.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(navigation.waitForExistence(timeout: 5))
        openSidebar(app, navigation: navigation)
        app.buttons["navigation.workspaces"].tap()
        XCTAssertTrue(app.buttons["workspaces.all"].waitForExistence(timeout: 5))
        app.buttons["workspaces.sidebar"].tap()
        XCTAssertTrue(newChat.exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.46)).tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))

        verifySidebarGesture(app)

        openSidebar(app, navigation: navigation)
        search.tap()
        let filter = app.textFields["navigation.search"]
        filter.tap()
        filter.typeText("qzxv-58927")
        XCTAssertFalse(newChat.exists)
        let empty = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["No matching conversations.", "没有匹配的对话。"])).firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        let clear = app.buttons.matching(NSPredicate(format: "label IN %@", ["Clear search", "清除搜索"])).firstMatch
        clear.tap()
        let chat = app.buttons.matching(identifier: "navigation.recentChat").firstMatch
        if chat.exists {
            let prefix = chat.label.prefix(while: { $0.isASCII && $0.isLetter }).prefix(4)
            if !prefix.isEmpty {
                filter.typeText(String(prefix))
                XCTAssertTrue(chat.waitForExistence(timeout: 5))
            }
            chat.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            XCTAssertTrue(navigation.waitForExistence(timeout: 10))
            openSidebar(app, navigation: navigation)
        } else {
            app.buttons["navigation.endSearch"].tap()
        }
        let settings = app.buttons["navigation.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        let download = app.buttons.matching(NSPredicate(format: "label IN %@", ["Download apps", "下载客户端"])).firstMatch
        XCTAssertFalse(download.exists)
        let name = settings.value as? String ?? ""
        XCTAssertFalse(name.isEmpty)
        settings.tap()
        let home = app.buttons["settings.close"]
        let account = app.buttons["settings-tab-general"]
        let general = app.buttons["settings-tab-appearance"]
        XCTAssertTrue(home.waitForExistence(timeout: 6))
        XCTAssertTrue(account.isHittable && general.isHittable)
        XCTAssertTrue(account.label.contains(name))
        XCTAssertLessThan(account.frame.midY, general.frame.midY)
        let improve = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["Help improve MoonBit 365", "帮助改进 MoonBit 365"])).firstMatch
        XCTAssertTrue(improve.waitForExistence(timeout: 8))
        keepScreenshot(app, name: "Unified settings")

        func back() {
            let button = app.navigationBars.buttons.firstMatch
            XCTAssertTrue(button.isHittable)
            button.tap()
        }
        account.tap()
        let logout = app.buttons.matching(NSPredicate(format: "label IN %@", ["Sign out", "退出登录"])).firstMatch
        XCTAssertTrue(logout.waitForExistence(timeout: 6))
        keepScreenshot(app, name: "Account")
        back()
        XCTAssertTrue(general.waitForExistence(timeout: 5))
        general.tap()
        let theme = app.webViews.switches.matching(NSPredicate(format: "label IN %@", ["Light", "浅色"])).firstMatch
        XCTAssertTrue(theme.waitForExistence(timeout: 6))
        keepScreenshot(app, name: "General")
        back()
        app.buttons["settings-tab-remote"].tap()
        let refresh = app.buttons.matching(NSPredicate(format: "label IN %@", ["Refresh", "刷新"])).firstMatch
        XCTAssertTrue(refresh.waitForExistence(timeout: 8))
        refresh.tap()
        keepScreenshot(app, name: "Devices")
        back()
        app.buttons["settings-tab-connectors"].tap()
        XCTAssertTrue(refresh.waitForExistence(timeout: 8))
        keepScreenshot(app, name: "MCP")
        back()
        app.buttons["settings-tab-data"].tap()
        let archive = app.webViews.staticTexts.matching(NSPredicate(format: "label IN %@", ["Archived conversations", "已归档对话"])).firstMatch
        XCTAssertTrue(archive.waitForExistence(timeout: 8))
        keepScreenshot(app, name: "Archive")
        back()
        XCTAssertTrue(account.waitForExistence(timeout: 8))
        home.tap()
        XCTAssertTrue(navigation.waitForExistence(timeout: 8))
        XCTAssertTrue(editor.exists)
        openSidebar(app, navigation: navigation)

        let skills = app.buttons["navigation.skills"]
        XCTAssertTrue(skills.waitForExistence(timeout: 5))
        skills.tap()
        let closeSkills = app.buttons["skills.close"]
        XCTAssertTrue(closeSkills.waitForExistence(timeout: 8))
        closeSkills.tap()
        openSidebar(app, navigation: navigation)

        XCTAssertFalse(app.buttons["navigation.manage"].exists)
        newChat.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let status = app.webViews.staticTexts.matching(NSPredicate(format: "label IN %@", ["Ready", "就绪", "New chat", "新建对话"]))
        XCTAssertEqual(status.count, 0)
        keepScreenshot(app, name: "Minimal chat header")
        XCTAssertTrue(navigation.waitForExistence(timeout: 5))
    }

    @MainActor func testSkillsFromNewChat() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.moonbit.moonbit365")
        app.launch()
        let navigation = app.buttons["navigation.open"]
        let login = app.buttons["welcome.github"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in navigation.exists || login.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 100), .completed)
        if login.exists { throw XCTSkip("The skills catalog needs a signed-in chat.") }
        openSidebar(app, navigation: navigation)
        app.buttons["navigation.newCloud"].tap()
        let greeting = app.webViews.staticTexts.matching(NSPredicate(format: "label IN %@", ["欢迎回来", "Welcome back"])).firstMatch
        XCTAssertTrue(greeting.waitForExistence(timeout: 8))
        XCTAssertEqual(greeting.frame.midY, app.frame.midY, accuracy: app.frame.height * 0.08)
        keepScreenshot(app, name: "Chat greeting")

        openSidebar(app, navigation: navigation)
        app.buttons["navigation.skills"].tap()
        let close = app.buttons["skills.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["skills.refresh"].exists)
        let tabs = app.segmentedControls.firstMatch
        XCTAssertTrue(tabs.exists)
        let catalog = app.webViews.otherElements.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@",
            "Discover", "发现")).firstMatch
        let firstSkill = catalog.buttons.firstMatch
        XCTAssertTrue(firstSkill.waitForExistence(timeout: 60))
        let name = firstSkill.label
        keepScreenshot(app, name: "Skills catalog")
        tabs.buttons.element(boundBy: 1).tap()
        let installed = app.webViews.otherElements.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@",
            "Installed", "已安装")).firstMatch
        XCTAssertTrue(installed.waitForExistence(timeout: 8))
        tabs.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(firstSkill.waitForExistence(timeout: 8))
        let search = app.webViews.descendants(matching: .any).matching(NSPredicate(
            format: "(elementType == %d OR elementType == %d) AND (label CONTAINS[c] %@ OR label CONTAINS %@)",
            XCUIElement.ElementType.searchField.rawValue, XCUIElement.ElementType.textField.rawValue, "Search", "搜索")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(name)
        let skill = catalog.buttons.matching(identifier: name).firstMatch
        XCTAssertTrue(skill.waitForExistence(timeout: 10))
        skill.tap()
        XCTAssertTrue(tabs.waitForNonExistence(timeout: 5))
        keepScreenshot(app, name: "Skill detail")
        close.tap()
        XCTAssertTrue(tabs.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(navigation.waitForExistence(timeout: 5))
    }

    @MainActor private func keepScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

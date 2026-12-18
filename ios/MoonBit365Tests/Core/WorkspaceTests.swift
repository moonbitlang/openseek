import XCTest
@testable import MoonBit365

final class WorkspaceTests: XCTestCase {
    func testRemoteWorkspaceFiltersCanDistinguishComputersWithTheSameName() {
        let east = ConsoleWorkspaces.Device(id: "remote.a", name: "Mac", hostname: "east.local", online: true, projectNotice: nil)
        let west = ConsoleWorkspaces.Device(id: "remote.b", name: "Mac", hostname: "west.local", online: true, projectNotice: nil)
        let offline = ConsoleWorkspaces.Device(id: "remote.c", name: "Office", hostname: nil, online: false, projectNotice: nil)
        let remote = ConsoleWorkspaces(account: "123", devices: [east, west, offline], projects: [], loading: false, inWorkspace: false, error: nil, actions: [])
        XCTAssertEqual(remote.displayName(for: east), "Mac · east.local")
        XCTAssertEqual(remote.displayName(for: west), "Mac · west.local")
        XCTAssertEqual(remote.displayName(for: offline), "Office")
    }

    func testWorkspaceActionsFromSharedShellFixture() throws {
        struct Fixture: Decodable {
            let workspaces: Snapshot<ConsoleWorkspaces>
        }
        let remote = try JSONDecoder().decode(Fixture.self, from: shellFixture()).workspaces.data
        let project = try XCTUnwrap(remote.projects.first)
        XCTAssertEqual(remote.devices.first?.id, project.id.channel)
        XCTAssertEqual(remote.account, project.id.account)
        XCTAssertTrue(remote.offersRefresh && project.offersNewChat && project.offersMore)
        XCTAssertEqual(Set(project.chats.map(\.session)).count, project.chats.count)
        XCTAssertTrue(project.chats.allSatisfy(\.offersOpen))
    }
}

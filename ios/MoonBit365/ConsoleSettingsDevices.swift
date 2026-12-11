import Foundation

struct ConsoleSettingsDevices: Decodable {
    struct Button: Decodable {
        let id, label: String
        let enabled: Bool

        func control(destructive: Bool = false) -> ConsoleSettings.Control {
            .init(id: id, label: label, kind: destructive ? .destructive : .button, enabled: enabled)
        }
    }

    struct Device: Decodable {
        let id, name, status: String
        let remove: Button?
    }

    let token: String
    let add: Button?
    let refresh: Button
    let devices: [Device]
    let empty: String?
    let alerts: [String]

    var actions: [ConsoleSettings.Control] {
        [add, refresh].compactMap { $0?.control() }
    }

    var rows: [ConsoleSettings.Row] {
        if let empty {
            return [.init(id: "empty", title: empty, detail: nil, values: nil, statuses: [], controls: [])]
        }
        return devices.map { device in
            .init(id: device.id, title: device.name, detail: nil, values: [device.status],
                  statuses: [], controls: device.remove.map { [$0.control(destructive: true)] } ?? [])
        }
    }
}

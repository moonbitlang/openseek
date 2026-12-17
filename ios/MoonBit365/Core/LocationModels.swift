import Foundation

enum ConsoleLocationAccuracy: String {
    case approximate
    case precise

    static func parse(from raw: Any) -> Self {
        guard let text = raw as? String,
              let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let desired = object["desired_accuracy"] as? String,
              let parsed = ConsoleLocationAccuracy(rawValue: desired) else {
            return .precise
        }
        return parsed
    }
}

struct ConsoleLocationPlace: Codable, Equatable, Sendable {
    var country: String?
    var province: String?
    var city: String?
    var district: String?
    var street: String?
    var neighborhood: String?
    var formattedAddress: String?

    enum CodingKeys: String, CodingKey {
        case country, province, city, district, street, neighborhood
        case formattedAddress = "formatted_address"
    }

    var isEmpty: Bool {
        [country, province, city, district, street, neighborhood, formattedAddress]
            .allSatisfy { ($0?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
    }

    static func from(
        country: String?,
        province: String?,
        city: String?,
        district: String?,
        street: String?,
        neighborhood: String?
    ) -> ConsoleLocationPlace? {
        func clean(_ value: String?) -> String? {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        let country = clean(country)
        let province = clean(province)
        let city = clean(city)
        let district = clean(district)
        let street = clean(street)
        let neighborhood = clean(neighborhood)

        var parts: [String] = []
        for candidate in [province, city, district, street, neighborhood] {
            guard let candidate, !parts.contains(candidate) else { continue }
            parts.append(candidate)
        }
        let hasCjk = parts.contains { part in
            part.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        }
        let formatted = parts.isEmpty ? country : parts.joined(separator: hasCjk ? "" : ", ")
        let place = ConsoleLocationPlace(
            country: country,
            province: province,
            city: city,
            district: district,
            street: street,
            neighborhood: neighborhood,
            formattedAddress: formatted
        )
        return place.isEmpty ? nil : place
    }
}

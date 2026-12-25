import Foundation

/// V34.2 — bewaarde lijsten lezen zonder alles of niets. Eén onderdeel dat niet te lezen is (kapot, of gemaakt door een
/// nieuwere versie) kostte eerst de hele lijst, en bij de volgende keer opslaan was die ook echt weg.
enum SafeDecode {
    /// Een onderdeel dat ook mag mislukken.
    struct Item<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) { value = try? T(from: decoder) }
    }
    /// Een plek in een video, in seconden. Onmogelijke waarden worden nil: naar een heel getal omzetten crasht, en één
    /// oneindige tijd hield het bewaren van alle tabs tegen.
    static func seconds(_ t: Double?) -> Double? { t.flatMap { $0 >= 0 && $0 < 1e9 ? $0 : nil } }
    /// nil = er staat niets, of het is helemaal geen lijst.
    static func list<T: Decodable>(_ type: T.Type = T.self, _ data: Data?) -> [T]? {
        data.flatMap { try? JSONDecoder().decode([Item<T>].self, from: $0) }?.compactMap(\.value)
    }
    static func dictionary<T: Decodable>(_ type: T.Type = T.self, _ data: Data?) -> [String: T]? {
        data.flatMap { try? JSONDecoder().decode([String: Item<T>].self, from: $0) }?.compactMapValues(\.value)
    }
}

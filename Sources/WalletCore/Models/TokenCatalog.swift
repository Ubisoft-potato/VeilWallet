import Foundation

public struct TokenPreset: Codable, Identifiable, Sendable {
    public let chainID: UInt64
    public let contract: String
    public let symbol: String
    public let name: String
    public let decimals: Int
    public let logo: String
    public let provenance: String
    public let source: String
    public let token: Token

    private enum CodingKeys: String, CodingKey {
        case chainID, contract, symbol, name, decimals, logo, provenance, source
    }
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        chainID = try fields.decode(UInt64.self, forKey: .chainID)
        contract = try fields.decode(String.self, forKey: .contract)
        symbol = try fields.decode(String.self, forKey: .symbol)
        name = try fields.decode(String.self, forKey: .name)
        decimals = try fields.decode(Int.self, forKey: .decimals)
        logo = try fields.decode(String.self, forKey: .logo)
        provenance = try fields.decode(String.self, forKey: .provenance)
        source = try fields.decode(String.self, forKey: .source)
        token = try Token(chainID: chainID, contract: contract, symbol: symbol, decimals: decimals)
    }
    public var id: String { token.id }
}
public enum TokenCatalog {
    public static let all: [TokenPreset] = {
        guard let url = Bundle.module.url(forResource: "token-presets", withExtension: "json"), let data = try? Data(contentsOf: url), let values = try? JSONDecoder().decode([TokenPreset].self, from: data) else { return [] }
        guard Set(values.map(\.id)).count == values.count else { return [] }
        return values
    }()
    private static let indexed = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    private static let tokens = all.map(\.token)
    private static let byChain = Dictionary(grouping: tokens, by: \.chainID)
    public static func preset(for token: Token) -> TokenPreset? { indexed[token.id] }
    public static func on(_ chainID: UInt64, custom: [Token]) -> [Token] {
        let pinned = byChain[chainID] ?? []
        if custom.isEmpty { return pinned }
        return merge(pinned, custom.filter { $0.chainID == chainID })
    }
    public static func merged(with custom: [Token]) -> [Token] {
        custom.isEmpty ? tokens : merge(tokens, custom)
    }
    private static func merge(_ pinned: [Token], _ custom: [Token]) -> [Token] {
        var result = pinned, ids = Set(result.map(\.id))
        for token in custom where ids.insert(token.id).inserted { result.append(token) }
        return result
    }
}

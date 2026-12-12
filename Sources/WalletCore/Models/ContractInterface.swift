import Foundation
import BigInt

public struct ABIParameter: Equatable, Sendable {
    public let name: String
    public let type: String
    public init(name: String, type: String) { self.name = name; self.type = type }
    static func parse(_ object: [String: Any], depth: Int = 0) throws -> Self {
        guard depth <= 6, let raw = object["type"] as? String, !raw.isEmpty, raw.utf8.count <= 512 else { throw WalletError.invalid(L("contract.abi_unsupported_type")) }
        let split = raw.firstIndex(of: "[") ?? raw.endIndex
        let base = String(raw[..<split]), suffix = String(raw[split...])
        let canonical: String
        if base == "tuple" {
            guard let components = object["components"] as? [[String: Any]], !components.isEmpty, components.count <= 32 else { throw WalletError.invalid(L("contract.abi_unsupported_type")) }
            canonical = "(" + (try components.map { try parse($0, depth: depth + 1).type }).joined(separator: ",") + ")" + suffix
        } else { canonical = (base == "uint" ? "uint256" : base == "int" ? "int256" : base == "address payable" ? "address" : base) + suffix }
        guard try ContractABI.types("f(" + canonical + ")") == [canonical] else { throw WalletError.invalid(L("contract.abi_unsupported_type")) }
        let name = object["name"] as? String ?? ""
        guard name.utf8.count <= 128, name.isEmpty || name.range(of: #"^[A-Za-z_$][A-Za-z0-9_$]*$"#, options: .regularExpression) != nil else { throw WalletError.invalid(L("contract.abi_invalid")) }
        return Self(name: name, type: canonical)
    }
}
public struct ABIFunction: Identifiable, Equatable, Sendable {
    public enum Mutability: String, Sendable { case pure, view, nonpayable, payable }
    public let name: String
    public let inputs: [ABIParameter]
    public let outputs: [ABIParameter]
    public let mutability: Mutability
    public var signature: String { name + "(" + inputs.map(\.type).joined(separator: ",") + ")" }
    public var id: String { signature }
    public var readOnly: Bool { mutability == .view || mutability == .pure }
    public var payable: Bool { mutability == .payable }
    public init(name: String, inputs: [ABIParameter], outputs: [ABIParameter], mutability: Mutability) {
        self.name = name; self.inputs = inputs; self.outputs = outputs; self.mutability = mutability
    }
    public func encodedArguments(_ values: [String], family: NetworkFamily) throws -> [String] {
        let normalized = family == .tron ? try ContractABI.mapAddresses(types: inputs.map(\.type), arguments: values, transform: TronAddress.evm) : values
        _ = try ContractABI.encode(signature: signature, arguments: normalized)
        return normalized
    }
    public func decodedOutput(_ data: Data, family: NetworkFamily) throws -> [String] {
        let values = try ContractABI.decode(types: outputs.map(\.type), data: data)
        return family == .tron ? try ContractABI.mapAddresses(types: outputs.map(\.type), arguments: values, transform: TronAddress.base58) : values
    }
    public func validateNativeValue(_ amount: BigUInt) throws {
        guard amount == 0 || payable else { throw WalletError.invalid(L("contract.nonpayable_value")) }
    }
    static func parse(_ entry: [String: Any]) throws -> Self {
        guard let name = entry["name"] as? String, name.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil else { throw WalletError.invalid(L("contract.abi_invalid")) }
        func parameters(_ field: String) throws -> [ABIParameter] {
            guard entry[field] == nil || entry[field] is [[String: Any]] else { throw WalletError.invalid(L("contract.abi_invalid")) }
            let objects = entry[field] as? [[String: Any]] ?? []
            guard objects.count <= 32 else { throw WalletError.invalid(L("contract.abi_invalid")) }; return try objects.map { try ABIParameter.parse($0) }
        }
        let mutability: Mutability
        if let state = entry["stateMutability"] as? String {
            guard let value = Mutability(rawValue: state.lowercased()) else { throw WalletError.invalid(L("contract.abi_invalid")) }; mutability = value
        } else if entry["constant"] as? Bool == true { mutability = .view }
        else { mutability = entry["payable"] as? Bool == true ? .payable : .nonpayable }
        guard entry["constant"] as? Bool != true || [.view, .pure].contains(mutability), entry["payable"] as? Bool != true || mutability == .payable else { throw WalletError.invalid(L("contract.abi_invalid")) }
        let function = Self(name: name, inputs: try parameters("inputs"), outputs: try parameters("outputs"), mutability: mutability)
        _ = try ContractABI.types(function.signature); return function
    }
}
public struct ContractInterface: Sendable {
    public let functions: [ABIFunction]
    public let unsupportedCount: Int
    public init(data: Data) throws {
        guard data.count <= 512 * 1024 else { throw WalletError.invalid(L("contract.abi_too_large")) }
        func entries(_ value: Any, depth: Int = 0) throws -> [[String: Any]] {
            guard depth <= 3 else { throw WalletError.invalid(L("contract.abi_invalid")) }
            if let array = value as? [[String: Any]] { return array }
            if let object = value as? [String: Any], let nested = object["abi"] ?? object["entrys"] { return try entries(nested, depth: depth + 1) }
            if let string = value as? String, let bytes = string.data(using: .utf8) { return try entries(JSONSerialization.jsonObject(with: bytes), depth: depth + 1) }
            throw WalletError.invalid(L("contract.abi_invalid"))
        }
        let rows = try entries(JSONSerialization.jsonObject(with: data))
        guard rows.count <= 512 else { throw WalletError.invalid(L("contract.abi_too_large")) }
        var result: [String: ABIFunction] = [:], selectors: [String: String] = [:], unsupported = 0
        for entry in rows {
            let kind = (entry["type"] as? String)?.lowercased()
            guard kind == "function" || (kind == nil && entry["name"] != nil) else { continue }
            let function: ABIFunction
            do { function = try ABIFunction.parse(entry) } catch { unsupported += 1; continue }
            let selector = Data(Data(function.signature.utf8).keccak256.prefix(4)).hexString
            if let old = result[function.id], old != function { throw WalletError.invalid(L("contract.abi_ambiguous")) }
            if let old = selectors[selector], old != function.signature { throw WalletError.invalid(L("contract.abi_ambiguous")) }
            result[function.id] = function; selectors[selector] = function.signature
        }
        guard !result.isEmpty, result.count <= 256 else { throw WalletError.invalid(L("contract.abi_no_functions")) }
        functions = result.values.sorted { $0.signature < $1.signature }; unsupportedCount = unsupported
    }
    public static let token: ContractInterface = {
        // A standard interface, not a claim that every deployment returns the
        // optional bool values. Full deployment ABIs can replace it explicitly.
        let definitions: [(String, [(String, String)], [String], String)] = [
            ("name", [], ["string"], "view"), ("symbol", [], ["string"], "view"), ("decimals", [], ["uint8"], "view"),
            ("totalSupply", [], ["uint256"], "view"), ("balanceOf", [("account", "address")], ["uint256"], "view"),
            ("allowance", [("owner", "address"), ("spender", "address")], ["uint256"], "view"),
            ("transfer", [("to", "address"), ("amount", "uint256")], ["bool"], "nonpayable"),
            ("approve", [("spender", "address"), ("amount", "uint256")], ["bool"], "nonpayable"),
            ("transferFrom", [("from", "address"), ("to", "address"), ("amount", "uint256")], ["bool"], "nonpayable")]
        let rows = definitions.map { name, inputs, outputs, state -> [String: Any] in
            ["type": "function", "name": name, "inputs": inputs.map { ["name": $0.0, "type": $0.1] }, "outputs": outputs.map { ["name": "", "type": $0] }, "stateMutability": state]
        }
        return try! ContractInterface(data: JSONSerialization.data(withJSONObject: rows))
    }()
}

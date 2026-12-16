import Foundation
import BigInt

extension PortfolioClient {
    public typealias Reading = Result<BigUInt, WalletError>
    public typealias Receiver = (AssetQuery, Reading) async throws -> Void

    /// One wallet, network and account per run. Send no address until identity
    /// checks have passed. The caller can publish the native balance immediately.
    public func scan(_ queries: [AssetQuery], receive: Receiver) async throws {
        try await scan(queries, prepared: nil, receive: receive)
    }
    func scan(_ queries: [AssetQuery], prepared: NativeBalanceClient?, receive: Receiver) async throws {
        guard let first = queries.first else { return }
        let sender = first.account.networkAddress, chain = first.chain
        guard queries.allSatisfy({ $0.automatic && $0.walletID == first.walletID && $0.chain == chain &&
            $0.account.profileID == first.account.profileID && $0.account.networkAddress == sender }),
            Set(queries.map(\.id)).count == queries.count else { throw WalletError.invalid(L("message.invalid_address")) }
        try Task.checkCancellation()
        let key = isolation + ":" + first.walletID.uuidString + ":" + String(chain.id)
        if let prepared {
            guard prepared.chain == chain.balanceNetwork, prepared.isolation == key else { throw WalletError.networkBlocked }
        }
        if chain.isEVM {
            guard Ethereum.validateAddress(sender) else { throw WalletError.invalid(L("message.invalid_address")) }
            let rpc = RPCClient(transport: transport, chain: chain, isolation: key)
            try await rpc.verifyChain()
            if let native = queries.first(where: { $0.token == nil }) {
                try await receive(native, reading { try await rpc.balance(address: sender) })
            }
            let tokens = queries.filter { $0.token != nil }
            var batchSupported = true
            for start in stride(from: 0, to: tokens.count, by: 3) {
                try Task.checkCancellation()
                let part = Array(tokens[start..<min(start + 3, tokens.count)])
                if batchSupported, part.count >= 2 {
                    do {
                        let results = try await batch(part, sender: sender, key: key)
                        for (query, value) in zip(part, results) { try await receive(query, value) }
                        if results.contains(where: { if case .failure(.http(429)) = $0 { true } else { false } }) {
                            throw WalletError.http(429)
                        }
                        continue
                    } catch BatchError.unsupported { batchSupported = false }
                }
                for query in part {
                    try Task.checkCancellation()
                    guard let token = query.token else { throw WalletError.invalid(L("message.invalid_address")) }
                    try await receive(query, reading {
                        try await rpc.verifyContract(token.contract)
                        let call = try ContractInvocation(contract: token.contract, signature: "decimals()", arguments: [])
                        let decimals = try ContractABI.uint(await rpc.simulate(call, sender: nil))
                        guard decimals == BigUInt(token.decimals) else { throw WalletError.invalid(L("message.on_chain_token_decimals_differ_from_local_configuration_a_potentially")) }
                        return try await rpc.balance(address: sender, token: token)
                    })
                }
            }
        } else if chain.family == .tron {
            guard TronAddress.validate(sender) else { throw WalletError.invalid(L("message.invalid_tron_caller_account")) }
            let tron = TronContractClient(transport: transport, chain: chain, isolation: key)
            if prepared == nil { try await tron.verifyChain() }
            for query in queries {
                try Task.checkCancellation()
                try await receive(query, reading {
                    guard let token = query.token else {
                        return try await NativeBalanceClient(transport: transport, chain: chain, isolation: key).verifiedTronBalance(sender)
                    }
                    try await tron.verifyCode(token.contract)
                    let decimals = try ContractABI.uint(await tron.simulate(TronInvocation(contract: token.contract, signature: "decimals()", arguments: []), sender: token.contract).output)
                    guard decimals == BigUInt(token.decimals) else { throw WalletError.invalid(L("message.on_chain_trc20_decimals_differ_from_local_configuration")) }
                    let call = try TronInvocation(contract: token.contract, signature: "balanceOf(address)", arguments: [TronAddress.evm(sender)])
                    return try ContractABI.uint(await tron.simulate(call, sender: token.contract).output)
                })
            }
        } else {
            guard queries.count == 1, first.token == nil else { throw WalletError.invalid(L("message.token_balances_are_unsupported_for_this_protocol")) }
            let native = prepared ?? NativeBalanceClient(transport: transport, chain: chain.balanceNetwork, isolation: key)
            try await receive(first, reading { try await native.balance(account: first.account) })
        }
    }

    // A host-wide rejection stops the rest of this account. A malformed token
    // or contract failure does not prevent its siblings from being queried.
    private func reading(_ operation: () async throws -> BigUInt) async throws -> Reading {
        do { return .success(try await operation()) }
        catch let error as WalletError {
            switch error {
            case .networkBlocked, .rateLimited, .http(403), .http(429), .rpcRejected(429), .http(503): throw error
            default: return .failure(error)
            }
        } catch is CancellationError { throw CancellationError() }
        catch { return .failure(.invalid(L("message.rpc_response_does_not_match"))) }
    }

    private enum BatchError: Error { case unsupported }

    /// Only fixed code, precision and balance getters. Never batch across
    /// wallets, endpoints, chains or accounts. Responses may arrive unordered.
    private func batch(_ part: [AssetQuery], sender: String, key: String) async throws -> [Reading] {
        guard let url = URL(string: part[0].chain.rpcURL) else { throw WalletError.invalid(L("message.invalid_url")) }
        var ids = [String](), calls = [JSONValue]()
        func add(_ method: String, _ argument: JSONValue) {
            let id = UUID().uuidString
            ids.append(id)
            calls.append(.object(["jsonrpc": .string("2.0"), "id": .string(id), "method": .string(method),
                                  "params": .array([argument, .string("latest")])]))
        }
        let balanceData = "0x70a08231" + String(repeating: "0", count: 24) + sender.dropFirst(2)
        for query in part {
            guard let token = query.token, Ethereum.validateAddress(token.contract) else { throw WalletError.invalid(L("message.invalid_address")) }
            add("eth_getCode", .string(token.contract))
            add("eth_call", .object(["to": .string(token.contract), "data": .string("0x313ce567")]))
            add("eth_call", .object(["to": .string(token.contract), "data": .string(balanceData)]))
        }
        let request = try PrivateRequest(url: url, body: JSONEncoder().encode(calls), isolation: key, policy: .read)
        let data: Data
        do { data = try await transport.execute(request) }
        catch WalletError.http(let status) where [400, 413, 415].contains(status) { throw BatchError.unsupported }
        let response = try JSONDecoder().decode(JSONValue.self, from: data)
        if case .number(let code) = response["error"]?["code"], [-32600, -32601].contains(code) { throw BatchError.unsupported }
        let mismatch = WalletError.invalid(L("message.rpc_response_does_not_match"))
        guard case .array(let rows) = response, !rows.isEmpty, rows.count <= ids.count else { throw mismatch }
        var indexed: [String: JSONValue] = [:]
        for row in rows {
            guard row["jsonrpc"] == .string("2.0"), let id = row["id"]?.string,
                  ids.contains(id), indexed[id] == nil else { throw mismatch }
            indexed[id] = row
        }
        func result(_ index: Int) throws -> String {
            guard let row = indexed[ids[index]] else { throw mismatch }
            if let error = row["error"], error != .null {
                guard case .number(let code) = error["code"] else { throw mismatch }
                throw WalletError.rpcRejected(code)
            }
            guard let text = row["result"]?.string, text.hasPrefix("0x") else { throw mismatch }
            return text
        }
        return part.indices.map { i in
            do {
                let rows = ids[(i * 3)..<(i * 3 + 3)].compactMap { indexed[$0] }
                if rows.contains(where: PrivateRequest.throttledRow) { throw WalletError.http(429) }
                guard !(try Data(strictHex: result(i * 3))).isEmpty else { throw WalletError.invalid(L("message.no_deployed_contract_code_at_the_destination_address")) }
                guard try ContractABI.uint(Data(strictHex: result(i * 3 + 1))) == BigUInt(part[i].decimals) else {
                    throw WalletError.invalid(L("message.on_chain_token_decimals_differ_from_local_configuration_a_potentially"))
                }
                return .success(try ContractABI.uint(Data(strictHex: result(i * 3 + 2))))
            } catch let error as WalletError { return .failure(error) }
            catch { return .failure(mismatch) }
        }
    }
}

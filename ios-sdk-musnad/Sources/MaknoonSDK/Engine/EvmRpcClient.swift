// Read-only JSON-RPC, scoped to what registry verification needs: `eth_call`
// and `eth_getTransactionReceipt`. Nothing here can send a transaction, which
// is deliberate: an identity read path should not carry the ability to spend.
//
// Not a port of the app's `EthereumRPCClient`. That one is coupled to the app
// (localized error strings through `Loc.t`, `EthereumWeiValue`) and carries the
// send surface. This is the read half with no app dependencies.

import Foundation

struct EvmRpcClient: Sendable {

    enum Failure: Error, LocalizedError, Sendable {
        case badURL(String)
        case transport(String)
        case http(status: Int, body: String)
        case rpc(code: Int, message: String)
        case malformed(String)

        var errorDescription: String? {
            switch self {
            case .badURL(let s): return "Not a usable RPC URL: \(s)"
            case .transport(let m): return "RPC transport failed: \(m)"
            case .http(let status, let body): return "RPC HTTP \(status): \(body.prefix(200))"
            case .rpc(let code, let message): return "RPC error \(code): \(message)"
            case .malformed(let m): return "Malformed RPC response: \(m)"
            }
        }
    }

    let url: URL
    private let session: URLSession

    /// Fails rather than falling back to a default endpoint. A silent fallback
    /// would read a different chain than the caller configured.
    init(urlString: String, session: URLSession = .shared) throws {
        guard let u = URL(string: urlString), let scheme = u.scheme?.lowercased(),
              scheme == "https" || scheme == "http", u.host != nil
        else { throw Failure.badURL(urlString) }
        self.url = u
        self.session = session
    }

    /// `eth_call` at `latest`, returning the raw `0x`-prefixed result.
    func ethCall(to address: String, data: Data) async throws -> String {
        let params: [JSONValue] = [
            .object(["to": .string(address), "data": .string(Hex.encode(data))]),
            .string("latest"),
        ]
        let result = try await send(method: "eth_call", params: params)
        guard case .string(let hex) = result else {
            throw Failure.malformed("eth_call did not return a hex string")
        }
        return hex
    }

    /// A transaction receipt, or nil when the node does not know the hash
    /// (unmined, pruned, or wrong chain). Nil is a real answer here, not a
    /// failure, so it is not an error case.
    func transactionReceipt(_ txHash: String) async throws -> TxReceipt? {
        let result = try await send(method: "eth_getTransactionReceipt", params: [.string(txHash)])
        if case .null = result { return nil }
        guard case .object(let o) = result else {
            throw Failure.malformed("eth_getTransactionReceipt did not return an object")
        }
        return TxReceipt(o)
    }

    struct TxReceipt: Sendable {
        struct Log: Sendable {
            let address: String
            let topics: [String]
        }
        let logs: [Log]

        init(_ o: [String: JSONValue]) {
            guard case .array(let raw)? = o["logs"] else { logs = []; return }
            logs = raw.compactMap { entry in
                guard case .object(let l) = entry,
                      case .string(let address)? = l["address"],
                      case .array(let topicValues)? = l["topics"]
                else { return nil }
                let topics = topicValues.compactMap { value -> String? in
                    guard case .string(let t) = value else { return nil }
                    return t
                }
                return Log(address: address, topics: topics)
            }
        }
    }

    // MARK: - transport

    private func send(method: String, params: [JSONValue]) async throws -> JSONValue {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let envelope = JSONValue.object([
            "jsonrpc": .string("2.0"),
            "id": .number(1),
            "method": .string(method),
            "params": .array(params),
        ])
        request.httpBody = try JSONEncoder().encode(envelope)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Failure.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw Failure.malformed("no HTTP response")
        }
        guard 200..<300 ~= http.statusCode else {
            throw Failure.http(status: http.statusCode, body: String(decoding: data, as: UTF8.self))
        }
        guard case .object(let body) = try JSONDecoder().decode(JSONValue.self, from: data) else {
            throw Failure.malformed("response was not a JSON object")
        }
        // A JSON-RPC error is reported before the result is read: some nodes
        // send both, and the result is meaningless when `error` is present.
        if case .object(let e)? = body["error"] {
            var code = 0
            if case .number(let c)? = e["code"] { code = Int(c) }
            var message = "unspecified"
            if case .string(let m)? = e["message"] { message = m }
            throw Failure.rpc(code: code, message: message)
        }
        guard let result = body["result"] else {
            throw Failure.malformed("response carried neither result nor error")
        }
        return result
    }
}

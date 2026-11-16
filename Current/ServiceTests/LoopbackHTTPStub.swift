import Foundation
import Network
import XCTest

/// Binds only 127.0.0.1 on a random port. Synthetic requests never leave the simulator.
final class LoopbackHTTPStub: @unchecked Sendable {
    struct Response {
        var status: Int = 200
        var body: String
        var headers: [String: String] = [:]
    }
    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.sean.tender.service-tests.loopback")
    private let lock = NSLock()
    private var requests: [String] = []
    private var connections: [NWConnection] = []
    private let response: Response
    var recordedRequests: [String] { lock.withLock { requests } }
    var serverURL: String { "http://127.0.0.1:\(listener.port!.rawValue)" }

    private init(response: Response) throws {
        self.response = response
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    static func start(_ response: Response) async throws -> LoopbackHTTPStub {
        let stub = try LoopbackHTTPStub(response: response)
        let ready = XCTestExpectation(description: "Loopback HTTP listener ready")
        stub.listener.stateUpdateHandler = { state in
            if case .ready = state { ready.fulfill() }
        }
        stub.listener.newConnectionHandler = { [weak stub] connection in
            guard let stub else { connection.cancel(); return }
            stub.lock.withLock { stub.connections.append(connection) }
            connection.start(queue: stub.queue)
            stub.receive(connection, accumulated: Data())
        }
        stub.listener.start(queue: stub.queue)
        let result = await XCTWaiter.fulfillment(of: [ready], timeout: 5)
        guard result == .completed, stub.listener.port != nil else {
            stub.stop()
            throw NSError(domain: "TenderServiceTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Loopback test server could not start"])
        }
        return stub
    }

    func stop() {
        listener.cancel()
        let active = lock.withLock { connections }
        active.forEach { $0.cancel() }
    }

    private func receive(_ connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self else { return }
            let all = accumulated + (data ?? Data())
            if let request = String(data: all, encoding: .utf8), let separator = request.range(of: "\r\n\r\n") {
                let header = String(request[..<separator.lowerBound])
                let contentLength = header.components(separatedBy: "\r\n").first {
                    $0.lowercased().hasPrefix("content-length:")
                }.flatMap { Int($0.split(separator: ":", maxSplits: 1)[1].trimmingCharacters(in: .whitespaces)) } ?? 0
                if request[separator.upperBound...].utf8.count >= contentLength {
                    self.lock.withLock { self.requests.append(request) }
                    var headers = self.response.headers
                    let body = Data(self.response.body.utf8)
                    headers["Content-Length"] = String(body.count)
                    headers["Content-Type"] = "application/json"
                    headers["Connection"] = "close"
                    let head = "HTTP/1.1 \(self.response.status) Synthetic\r\n" + headers.map { "\($0.key): \($0.value)\r\n" }.joined() + "\r\n"
                    connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
                    return
                }
            }
            if complete || error != nil || all.count > 1_000_000 { connection.cancel() }
            else { self.receive(connection, accumulated: all) }
        }
    }
}

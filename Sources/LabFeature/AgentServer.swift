#if os(macOS)
import Foundation
import MCP
import NIOCore
import NIOHTTP1
import NIOPosix

/// The door for AI agents: the Model Context Protocol over HTTP, for programs on this Mac that know the token.
///
/// The SDK does the protocol and refuses web pages (`OriginValidator`). This only moves HTTP in and out.
struct AgentServer: Sendable {
    typealias Connection = NIOAsyncChannel<HTTPServerRequestPart, HTTPServerResponsePart>

    /// A command takes some hundred bytes.
    private static let maxBodySize = 1 << 20

    let port: Int
    private let listener: NIOAsyncChannel<Connection, Never>
    private let transport: StatelessHTTPServerTransport
    private let server: Server
    private let token: String

    /// Opens the port, 0 for any free one. Nothing is answered before `run`.
    init(server: Server, token: String, port: Int) async throws {
        listener = try await ServerBootstrap(group: .singletonMultiThreadedEventLoopGroup)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .bind(host: "127.0.0.1", port: port) { channel in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.configureHTTPServerPipeline()
                    return try Connection(wrappingChannelSynchronously: channel)
                }
            }
        self.port = listener.channel.localAddress?.port ?? port
        self.server = server
        self.token = token
        transport = StatelessHTTPServerTransport(validators: [
            OriginValidator.localhost(port: self.port), AcceptHeaderValidator(mode: .requiresJSON),
            ContentTypeValidator(), ProtocolVersionValidator(),
        ])
    }

    /// Answers until the task is cancelled, then closes the port.
    func run() async throws {
        try await server.start(transport: transport)
        do {
            try await listener.executeThenClose { connections in
                try await withThrowingDiscardingTaskGroup { group in
                    for try await connection in connections {
                        // A connection that breaks is its client's problem.
                        group.addTask { try? await serve(connection) }
                    }
                }
            }
        } catch {
            await server.stop()
            throw error
        }
        await server.stop()
    }

    private func serve(_ connection: Connection) async throws {
        try await connection.executeThenClose { inbound, outbound in
            var head: HTTPRequestHead?
            var body = Data()
            for try await part in inbound {
                switch part {
                case .head(let new):
                    guard isAllowed(new) else {
                        return try await write(.error(statusCode: 401, .invalidRequest("Wrong token")), to: outbound)
                    }
                    (head, body) = (new, Data())
                case .body(let bytes):
                    guard body.count + bytes.readableBytes <= Self.maxBodySize else {
                        return try await write(.error(statusCode: 413, .invalidRequest("Too large")), to: outbound)
                    }
                    body.append(contentsOf: bytes.readableBytesView)
                case .end:
                    guard let head else { return }
                    try await write(answer(head, body), to: outbound)
                    if !head.isKeepAlive { return }
                }
            }
        }
    }

    private func answer(_ head: HTTPRequestHead, _ body: Data) async -> HTTPResponse {
        guard head.uri == "/mcp" else { return .error(statusCode: 404, .invalidRequest("Not found")) }
        return await transport.handleRequest(
            HTTPRequest(
                method: head.method.rawValue, headerFields: Array(head.headers), body: body.isEmpty ? nil : body,
                path: head.uri))
    }

    /// Takes as long whichever character is wrong.
    private func isAllowed(_ head: HTTPRequestHead) -> Bool {
        let given = Array((head.headers.first(name: "Authorization") ?? "").utf8)
        let expected = Array("Bearer \(token)".utf8)
        return given.count == expected.count && zip(given, expected).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private func write(
        _ response: HTTPResponse, to outbound: NIOAsyncChannelOutboundWriter<HTTPServerResponsePart>
    ) async throws {
        var headers = HTTPHeaders(response.headers.map { ($0.key, $0.value) })
        if case .stream = response.body {
        } else {
            var length = 0
            if case .data(let data) = response.body { length = data.count }
            headers.replaceOrAdd(name: "Content-Length", value: "\(length)")
        }
        let status = HTTPResponseStatus(statusCode: response.statusCode)
        try await outbound.write(.head(HTTPResponseHead(version: .http1_1, status: status, headers: headers)))
        switch response.body {
        case .empty: break
        case .data(let data): try await outbound.write(.body(.byteBuffer(ByteBuffer(bytes: data))))
        case .stream(let events):
            for try await event in events { try await outbound.write(.body(.byteBuffer(ByteBuffer(bytes: event)))) }
        }
        try await outbound.write(.end(nil))
    }
}
#endif

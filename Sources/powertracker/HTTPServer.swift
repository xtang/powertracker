import Foundation
import Network

struct HTTPRequest {
    let method: String
    let path: String
    let query: [String: String]
}

struct HTTPResponse {
    var status = 200
    var contentType = "application/json; charset=utf-8"
    var body = Data()

    static func json(_ obj: Any) -> HTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [])) ?? Data("{}".utf8)
        return HTTPResponse(body: data)
    }
    static func text(_ s: String, type: String = "text/plain; charset=utf-8", status: Int = 200) -> HTTPResponse {
        HTTPResponse(status: status, contentType: type, body: Data(s.utf8))
    }
}

/// Minimal HTTP/1.1 server: GET/HEAD only, one request per connection.
final class HTTPServer {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "powertracker.http", attributes: .concurrent)
    private let route: (HTTPRequest) -> HTTPResponse

    init(host: String, port: UInt16, route: @escaping (HTTPRequest) -> HTTPResponse) throws {
        self.route = route
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        guard let p = NWEndpoint.Port(rawValue: port) else { throw StoreError.sqlite("bad port") }
        if ["0.0.0.0", "*", "::", ""].contains(host) {
            listener = try NWListener(using: params, on: p)
        } else {
            params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: p)
            listener = try NWListener(using: params)
        }
    }

    func start(onReady: @escaping () -> Void) {
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: onReady()
            case .failed(let err):
                log("http server failed: \(err)")
                exit(1)
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] c in self?.handle(c) }
        listener.start(queue: queue)
    }

    private func handle(_ c: NWConnection) {
        c.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 15) { c.cancel() }  // idle/slow clients
        var buffer = Data()
        let end = Data("\r\n\r\n".utf8)
        func receive() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, done, err in
                guard let self else { return c.cancel() }
                if let data { buffer.append(data) }
                if let r = buffer.range(of: end) {
                    self.respond(c, head: buffer[..<r.lowerBound])
                } else if err != nil || done || buffer.count > 32768 {
                    c.cancel()
                } else {
                    receive()
                }
            }
        }
        receive()
    }

    private func respond(_ c: NWConnection, head: Data) {
        let line = String(decoding: head, as: UTF8.self).split(separator: "\r\n").first.map(String.init) ?? ""
        let parts = line.split(separator: " ")
        var res: HTTPResponse
        var isHead = false
        if parts.count >= 2, parts[0] == "GET" || parts[0] == "HEAD" {
            isHead = parts[0] == "HEAD"
            let comps = URLComponents(string: String(parts[1]))
            var q: [String: String] = [:]
            for item in comps?.queryItems ?? [] { q[item.name] = item.value ?? "" }
            res = route(HTTPRequest(method: String(parts[0]), path: comps?.path ?? "/", query: q))
        } else {
            res = .text("method not allowed\n", status: 405)
        }
        let reason = [200: "OK", 400: "Bad Request", 404: "Not Found", 405: "Method Not Allowed"][res.status] ?? "OK"
        var header = "HTTP/1.1 \(res.status) \(reason)\r\n"
        header += "Content-Type: \(res.contentType)\r\n"
        header += "Content-Length: \(res.body.count)\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "X-Content-Type-Options: nosniff\r\n"
        header += "Connection: close\r\n\r\n"
        var out = Data(header.utf8)
        if !isHead { out.append(res.body) }
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }
}

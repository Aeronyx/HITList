import Foundation
import HITListCore
@testable import HITList

/// The relay's answers to Settings, as a picture needs them.
final class PretendConnectorRelay: URLProtocol {
    /// "$ASKED" in it is how often it was asked by then, which tells a test which of the answers has arrived.
    nonisolated(unsafe) static var status: String?
    nonisolated(unsafe) static var code = "{}"
    /// How often it was asked for its status.
    nonisolated(unsafe) static var asked = 0

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        if request.url?.path == ConnectorAPI.Endpoint.status.rawValue { Self.asked += 1 }
        let body = request.url?.path == ConnectorAPI.Endpoint.code.rawValue ? Self.code : Self.status?.replacingOccurrences(of: "$ASKED", with: "\(Self.asked)")
        let response = HTTPURLResponse(url: request.url!, statusCode: body == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((body ?? "{}").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

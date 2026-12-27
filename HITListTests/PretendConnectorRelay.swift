import Foundation
import HITListCore
@testable import HITList

/// The relay's answers to Settings, as a picture needs them.
final class PretendConnectorRelay: URLProtocol {
    nonisolated(unsafe) static var status: String?
    nonisolated(unsafe) static var code = "{}"

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let body = request.url?.path == ConnectorAPI.Endpoint.code.rawValue ? Self.code : Self.status
        let response = HTTPURLResponse(url: request.url!, statusCode: body == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((body ?? "{}").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

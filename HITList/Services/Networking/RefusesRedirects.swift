import Foundation

/// A session delegate that refuses every redirect, so a request's Authorization header never follows one to another
/// address: the redirect's own answer (a 3xx) is the answer. Shared by every client that carries a key (brief 200: the
/// Stream ring's relay; the Todoist client keeps its own private copy until its file moves to this one). A foreground
/// session only: a background session follows redirects whatever its delegate says.
final class RefusesRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

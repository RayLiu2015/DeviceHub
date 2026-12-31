import Foundation

/// Qiju policy. Only an explicitly opted-in read that actually timed out may retry once, directly.
/// Each attempt prepares a new request. Login, specifications and device writes never use this helper's retry path.
public enum CloudReadRoute {
    public static func eligible(_ path: String, _ parameters: Any) -> Bool {
        switch path {
        case "/v2/homeroom/gethome", "/v2/home/home_device_list", "/miotspec/prop/get": return true
        default:
            return path.hasPrefix("/home/rpc/") && (parameters as? [String: Any])?["method"] as? String == "get_prop"
        }
    }
    public static func timeout(_ failure: Error) -> Bool {
        var cause: NSError? = failure as NSError
        for _ in 0..<4 {
            guard let error = cause else { break }
            if error.domain == NSURLErrorDomain && error.code == NSURLErrorTimedOut { return true }
            if error.domain == NSPOSIXErrorDomain && error.code == Int(ETIMEDOUT) { return true }
            cause = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }
    public static func run<T>(path: String, parameters: Any, optIn: Bool,
                              request: (Bool) async throws -> T) async throws -> T {
        do { return try await request(false) }
        catch {
            guard optIn, eligible(path, parameters), timeout(error) else { throw error }
            try Task.checkCancellation()
            return try await request(true)
        }
    }
}

// Cloud requests carry private headers. Return redirects to the caller without replaying the request.
final class NoCloudRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    static let shared = NoCloudRedirect()
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

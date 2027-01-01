import Foundation
import SwiftSignalKit
import MtProtoKit

/// Files of stories that the server keeps in a cloud storage. Asked for a part of such a file, the server answers with
/// a link that is good for ten minutes, and the app loads the parts from there. Whenever that does not work, the server
/// is asked to pass the file on itself.
final class CloudFiles {
    enum Part {
        case data(Data)
        /// `refused` is set when the storage does not take the link, which may have been too old.
        case failure(refused: Bool)
    }
    
    private struct Link {
        let address: URL
        let until: Double
    }
    
    private struct State {
        var links: [String: Link] = [:]
        var avoidUntil: Double = 0.0
    }
    
    private static let linkGood: Double = 9.0 * 60.0
    private static let avoidance: Double = 2.0 * 60.0
    
    static let shared = CloudFiles()
    
    private let state = Atomic<State>(value: State())
    private let session: URLSession
    
    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12.0
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: configuration)
    }
    
    /// Whether to ask the server for links. Somebody who uses a proxy does not want other connections.
    func isUsable(network: Network) -> Bool {
        if network.context.apiEnvironment.socksProxySettings != nil {
            return false
        }
        let now = CFAbsoluteTimeGetCurrent()
        return self.state.with { state -> Bool in
            return state.avoidUntil <= now
        }
    }
    
    /// Takes the link out of an answer of the server; nil if it is none.
    func remember(resourceId: String, dcId: Int32, token: Data) -> URL? {
        guard dcId == 0, let string = String(data: token, encoding: .utf8), string.hasPrefix("https://"), let address = URL(string: string) else {
            return nil
        }
        let now = CFAbsoluteTimeGetCurrent()
        let _ = self.state.modify { state -> State in
            var state = state
            state.links = state.links.filter { $0.value.until > now }
            state.links[resourceId] = Link(address: address, until: now + CloudFiles.linkGood)
            return state
        }
        return address
    }
    
    /// A link that is still good.
    func link(resourceId: String) -> URL? {
        let now = CFAbsoluteTimeGetCurrent()
        return self.state.with { state -> URL? in
            guard let link = state.links[resourceId], link.until > now else {
                return nil
            }
            return link.address
        }
    }
    
    /// Returns false if the link was already replaced or forgotten.
    func forget(resourceId: String, address: URL) -> Bool {
        var found = false
        let _ = self.state.modify { state -> State in
            var state = state
            if let link = state.links[resourceId], link.address == address {
                state.links.removeValue(forKey: resourceId)
                found = true
            }
            return state
        }
        return found
    }
    
    func load(address: URL, range: Range<Int64>) -> Signal<Part, NoError> {
        return Signal { subscriber in
            var request = URLRequest(url: address)
            request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            
            let task = self.session.dataTask(with: request, completionHandler: { data, response, error in
                if let error = error as? URLError, error.code == .cancelled {
                    return
                }
                var result: Part = .failure(refused: false)
                if error == nil, let response = response as? HTTPURLResponse {
                    let length = Int64(data?.count ?? 0)
                    let isWhole = response.expectedContentLength < 0 || response.expectedContentLength == length
                    if response.statusCode == 416 {
                        // Behind the end of the file.
                        result = .data(Data())
                    } else if response.statusCode == 206 || (response.statusCode == 200 && range.lowerBound == 0) {
                        if let data, isWhole, length <= range.upperBound - range.lowerBound {
                            result = .data(data)
                        }
                    } else if response.statusCode < 500 {
                        result = .failure(refused: true)
                    }
                }
                if case .failure(refused: false) = result {
                    // Not the error itself: it has the link in it.
                    Logger.shared.log("CloudFiles", "the storage cannot be reached, code \((error as? URLError)?.code.rawValue ?? 0)")
                    let now = CFAbsoluteTimeGetCurrent()
                    let _ = self.state.modify { state -> State in
                        var state = state
                        state.avoidUntil = now + CloudFiles.avoidance
                        return state
                    }
                }
                subscriber.putNext(result)
                subscriber.putCompletion()
            })
            task.resume()
            
            return ActionDisposable {
                task.cancel()
            }
        }
    }
}

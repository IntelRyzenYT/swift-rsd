import Foundation
import Network
import Mutex
@_spi(Package) import RSDShared

struct DiscoveredEndpoint: Sendable {
    let host: String
    let port: UInt16

    init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }
}

enum EndpointDiscoveryError: LocalizedError {
    case serviceNotFound
    case couldNotResolve
    
    var errorDescription: String? {
        switch self {
        case .serviceNotFound:
            "The Remote Pairing service was not found."
        case .couldNotResolve:
            "The Remote Pairing endpoint could not resolve."
        }
    }
}

actor EndpointDiscovery {
    private let altIRK: Data?
    private let browser: NWBrowser
    private let queue = DispatchQueue(label: "com.intelryzen.endpoint-discovery")

    init(altIRK: Data? = nil) {
        self.altIRK = altIRK
        self.browser = NWBrowser(for: .bonjourWithTXTRecord(
            type: RSDConstants.ServiceTypes.remotePairingServiceType,
            domain: nil
        ), using: .tcp)
    }

    func discoverRemotePairEndpoint() async throws -> DiscoveredEndpoint {
        let browser = self.browser
        let hasResumed = Mutex(false)

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<DiscoveredEndpoint, Error>) in
            let finish: @Sendable (Result<DiscoveredEndpoint, Error>) -> Void = { result in
                let shouldResume = hasResumed.withLock { flag in
                    guard !flag else { return false }
                    flag = true
                    return true
                }
                guard shouldResume else { return }

                browser.browseResultsChangedHandler = nil
                browser.stateUpdateHandler = nil
                browser.cancel()
                continuation.resume(with: result)
            }

            browser.browseResultsChangedHandler = { [self] results, _ in
                Task {
                    do {
                        guard let endpoint = try await handleResults(results) else { return }
                        finish(.success(endpoint))
                    } catch {
                        finish(.failure(error))
                    }
                }
            }

            browser.stateUpdateHandler = { state in
                switch state {
                case .failed(let error):
                    finish(.failure(error))
                case .cancelled:
                    finish(.failure(CancellationError()))
                default:
                    break
                }
            }

            browser.start(queue: queue)
        }
    }

    private func handleResults(_ results: Set<NWBrowser.Result>) async throws -> DiscoveredEndpoint? {
        if let altIRK {
            if let result = results.first(where: { result in
                guard 
                    case let .bonjour(txt) = result.metadata,
                    let (identifier, authTag) = Self.resolve(txtRecord: txt)
                else {
                    return false
                }
                
                return SipHash.authTag(altIRK: altIRK, identifier: identifier) == authTag
            }) {
                return try await discoverEndpoint(at: result.endpoint)
            }
            return nil
        }

        guard let endpoint = results.first?.endpoint else { return nil }
        return try await discoverEndpoint(at: endpoint)
    }
    
    private static func resolve(txtRecord record: NWTXTRecord) -> (identifier: String, authTag: Data)? {
        guard 
            let identifier = record["identifier"], 
            let authTag = record["authTag"].flatMap({ Data(base64Encoded: $0) })
        else {
            return nil
        }
        
        return (identifier, authTag)
    }
    
    private func discoverEndpoint(at endpoint: NWEndpoint) async throws -> DiscoveredEndpoint {
        let connection = NWConnection(to: endpoint, using: .tcp)
        
        let hasResumed = Mutex(false)

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<DiscoveredEndpoint, Error>) in
            let finish: @Sendable (Result<DiscoveredEndpoint, Error>) -> Void = { result in
                let shouldResume = hasResumed.withLock { flag in
                    guard !flag else { return false }
                    flag = true
                    return true
                }
                guard shouldResume else { return }

                connection.stateUpdateHandler = nil
                connection.cancel()
                continuation.resume(with: result)
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard 
                        let remoteEndpoint = connection.currentPath?.remoteEndpoint,
                        case let .hostPort(host, port) = remoteEndpoint
                    else {
                        finish(.failure(EndpointDiscoveryError.couldNotResolve))
                        return
                    }
                    finish(.success(DiscoveredEndpoint(
                        host: String(describing: host),
                        port: port.rawValue
                    )))
                case .failed(let error):
                    finish(.failure(error))
                case .cancelled:
                    finish(.failure(CancellationError()))
                default:
                    break
                }
            }

            connection.start(queue: queue)
        }
    }
}
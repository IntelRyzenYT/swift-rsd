import Foundation
@_spi(Package) import RSDShared

public protocol RemoteService {
    static var serviceName: String { get }
    init(stream: any ByteStream) async throws
}

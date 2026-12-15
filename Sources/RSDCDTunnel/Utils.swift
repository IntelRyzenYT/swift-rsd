// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import CryptoKit
import Network
import Foundation

internal func makeTLSParameters(psk: SymmetricKey, identity: Data) -> NWParameters {
    let tlsOptions = NWProtocolTLS.Options()
    let securityOptions = tlsOptions.securityProtocolOptions
    
    sec_protocol_options_set_min_tls_protocol_version(securityOptions, .TLSv12)
    sec_protocol_options_set_max_tls_protocol_version(securityOptions, .TLSv12)
    
    let pskDispatchData = psk.withUnsafeBytes { DispatchData(bytes: $0) }
    let identityDispatchData = identity.withUnsafeBytes { DispatchData(bytes: $0) }
    
    sec_protocol_options_add_pre_shared_key(
        securityOptions,
        pskDispatchData as __DispatchData,
        identityDispatchData as __DispatchData
    )
    
    let suites: [UInt16] = [
        TLS_PSK_WITH_AES_256_CBC_SHA384,
        TLS_PSK_WITH_AES_128_CBC_SHA
    ]
    
    for cipherSuite in suites.compactMap({ tls_ciphersuite_t(rawValue: $0)}) {
        sec_protocol_options_append_tls_ciphersuite(securityOptions, cipherSuite)
    }
    
    sec_protocol_options_set_pre_shared_key_selection_block(securityOptions, { (_, _, completion) in
        completion(identityDispatchData as __DispatchData)
    }, DispatchQueue(label: "com.intelryzen.rsd.cdtunnel.tls.psk"))
    
    return NWParameters(tls: tlsOptions)
}
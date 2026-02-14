//
//  NIOSSLClientSupport.swift
//
//
//  Created by Codex on 14/02/2026.
//

@preconcurrency import NIO
@preconcurrency import NIOSSL

public enum ZenTLSClient {
    public static func connect(
        host: String,
        port: Int,
        group: EventLoopGroup,
        serverHostname: String? = nil,
        certificateVerification: CertificateVerification = .fullVerification
    ) async throws -> Channel {
        var configuration = TLSConfiguration.makeClientConfiguration()
        configuration.certificateVerification = certificateVerification
        let context = try NIOSSLContext(configuration: configuration)
        let tlsServerName = serverHostname ?? host
        
        let bootstrap = ClientBootstrap(group: group)
            .channelInitializer { channel in
                do {
                    try channel.pipeline.syncOperations.addHandler(
                        NIOSSLClientHandler(context: context, serverHostname: tlsServerName)
                    )
                    return channel.eventLoop.makeSucceededFuture(())
                } catch {
                    return channel.eventLoop.makeFailedFuture(error)
                }
            }
        
        return try await bootstrap.connect(host: host, port: port).get()
    }
}

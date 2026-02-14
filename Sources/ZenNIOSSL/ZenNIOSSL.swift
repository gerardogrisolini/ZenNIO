//
//  ZenNIOSSL.swift
//  
//
//  Created by Gerardo Grisolini on 28/10/2019.
//

import Logging
@preconcurrency import NIO
@preconcurrency import NIOSSL
@preconcurrency import NIOHTTP2
import NIOHTTP1
import ZenNIO

final class UnsafeSecureErrorHandlerBox: @unchecked Sendable {
    let value: ((ChannelHandlerContext, HTTPRequestHead, Error) -> EventLoopFuture<HttpResponse>)?
    
    init(_ value: ((ChannelHandlerContext, HTTPRequestHead, Error) -> EventLoopFuture<HttpResponse>)?) {
        self.value = value
    }
}

extension ZenNIO {

    private func addSSL(certFile: String, keyFile: String, http: HttpProtocol) throws -> NIOSSLContext {
        let cert = try NIOSSLCertificate.fromPEMFile(certFile)
        let key = try NIOSSLPrivateKey(file: keyFile, format: .pem)
        var config = TLSConfiguration.makeServerConfiguration(
            certificateChain: [.certificate(cert.first!)],
            privateKey: .privateKey(key)
        )
        config.applicationProtocols = [http.rawValue]
        ZenNIO.http = http
        return try NIOSSLContext(configuration: config)
    }
    
    public func startSecure(certFile: String, keyFile: String, http: HttpProtocol = .v1) throws {
        defer {
            try! threadPool?.syncShutdownGracefully()
            try! eventLoopGroup.syncShutdownGracefully()
        }

        let sslContext = try addSSL(certFile: certFile, keyFile: keyFile, http: http)
        let bootstrap = ServerBootstrap(group: eventLoopGroup)
            // Specify backlog and enable SO_REUSEADDR for the server itself
            .serverChannelOption(ChannelOptions.backlog, value: 256)
            .serverChannelOption(ChannelOptions.socket(SocketOptionLevel(SOL_SOCKET), SO_REUSEADDR), value: 1)
            // Set the handlers that are applied to the accepted Channels
            .childChannelInitializer { channel in
                do {
                    try channel.pipeline.syncOperations.addHandler(NIOSSLServerHandler(context: sslContext))
                } catch {
                    return channel.eventLoop.makeFailedFuture(error)
                }
                return channel.eventLoop.makeSucceededFuture(()).flatMap { () -> EventLoopFuture<Void> in
                    if ZenNIO.http == .v1 {
                        return channel.pipeline.configureHTTPServerPipeline(withErrorHandling: true).flatMap { () -> EventLoopFuture<Void> in
                            channel.pipeline.addHandlers([
                                //NIOHTTPRequestDecompressor(limit: .none),
                                HttpResponseCompressor(),
                                ServerHandler(fileIO: self.fileIO, errorHandler: self.errorHandler)
                            ])
                        }
                    }
                    return channel.configureHTTP2Pipeline(mode: .server) { streamChannel -> EventLoopFuture<Void> in
                            do {
                                try streamChannel.pipeline.syncOperations.addHandler(HTTP2FramePayloadToHTTP1ServerCodec())
                            } catch {
                                return streamChannel.eventLoop.makeFailedFuture(error)
                            }
                            return streamChannel.eventLoop.makeSucceededFuture(()).flatMap { () -> EventLoopFuture<Void> in
                                streamChannel.pipeline.addHandlers([
                                    //NIOHTTPRequestDecompressor(limit: .none),
                                    HttpResponseCompressor(),
                                    HTTP2ServerHandler(fileIO: self.fileIO, errorHandler: self.errorHandler)
                                ])
                            }.flatMap { () -> EventLoopFuture<Void> in
                                channel.pipeline.addHandlers(ErrorHandler())
                            }
                    }.flatMap { (_: HTTP2StreamMultiplexer) in
                        return channel.pipeline.addHandler(ErrorHandler())
                    }
                }
            }
            // Enable TCP_NODELAY and SO_REUSEADDR for the accepted Channels
            .childChannelOption(ChannelOptions.socket(IPPROTO_TCP, TCP_NODELAY), value: 1)
            .childChannelOption(ChannelOptions.socket(SocketOptionLevel(SOL_SOCKET), SO_REUSEADDR), value: 1)
            .childChannelOption(ChannelOptions.maxMessagesPerRead, value: 1)
            .childChannelOption(ChannelOptions.allowRemoteHalfClosure, value: true)
        
        channel = try { () -> Channel in
            return try bootstrap.bind(host: host, port: port).wait()
        }()
        
        guard let localAddress = channel?.localAddress else {
            fatalError("Address was unable to bind.")
        }
        
        (ZenIoC.shared.resolve() as Router).addDefaultPage()

        let log = "☯️ ZenNIO started on https://\(localAddress.ipAddress!):\(localAddress.port!) with \(numOfThreads) threads"
        (ZenIoC.shared.resolve() as Logger).info(Logger.Message(stringLiteral: log))

        // This will never unblock as we don't close the ServerChannel
        try channel?.closeFuture.wait()
    }
    
    public func startSecure(certFile: String, keyFile: String, http: HttpProtocol = .v1) async throws {
        do {
            let fileIO = self.fileIO
            let errorHandler = UnsafeSecureErrorHandlerBox(self.errorHandler)
            let sslContext = try addSSL(certFile: certFile, keyFile: keyFile, http: http)
            let bootstrap = ServerBootstrap(group: eventLoopGroup)
                .serverChannelOption(ChannelOptions.backlog, value: 256)
                .serverChannelOption(ChannelOptions.socket(SocketOptionLevel(SOL_SOCKET), SO_REUSEADDR), value: 1)
                .childChannelOption(ChannelOptions.socket(IPPROTO_TCP, TCP_NODELAY), value: 1)
                .childChannelOption(ChannelOptions.socket(SocketOptionLevel(SOL_SOCKET), SO_REUSEADDR), value: 1)
                .childChannelOption(ChannelOptions.maxMessagesPerRead, value: 1)
                .childChannelOption(ChannelOptions.allowRemoteHalfClosure, value: true)
            
            let server: NIOAsyncChannel<Channel, Never> = try await bootstrap.bind(host: host, port: port) { channel in
                do {
                    try channel.pipeline.syncOperations.addHandler(NIOSSLServerHandler(context: sslContext))
                } catch {
                    return channel.eventLoop.makeFailedFuture(error)
                }
                return channel.eventLoop.makeSucceededFuture(()).flatMap { () -> EventLoopFuture<Channel> in
                    if ZenNIO.http == .v1 {
                            return channel.pipeline.configureHTTPServerPipeline(withErrorHandling: true).flatMap { () -> EventLoopFuture<Channel> in
                                channel.pipeline.addHandlers([
                                    HttpResponseCompressor(),
                                    ServerHandler(fileIO: fileIO, errorHandler: errorHandler.value)
                                ]).map {
                                    channel
                                }
                            }
                        }
                    return channel.configureHTTP2Pipeline(mode: .server) { streamChannel -> EventLoopFuture<Void> in
                            do {
                                try streamChannel.pipeline.syncOperations.addHandler(HTTP2FramePayloadToHTTP1ServerCodec())
                            } catch {
                                return streamChannel.eventLoop.makeFailedFuture(error)
                            }
                            return streamChannel.eventLoop.makeSucceededFuture(()).flatMap { () -> EventLoopFuture<Void> in
                                streamChannel.pipeline.addHandlers([
                                    HttpResponseCompressor(),
                                    HTTP2ServerHandler(fileIO: fileIO, errorHandler: errorHandler.value)
                                ])
                            }.flatMap { () -> EventLoopFuture<Void> in
                                channel.pipeline.addHandlers(ErrorHandler())
                            }
                    }.flatMap { (_: HTTP2StreamMultiplexer) in
                        return channel.pipeline.addHandler(ErrorHandler()).map {
                            channel
                        }
                    }
                }
            }
            channel = server.channel
            
            guard let channel, let localAddress = channel.localAddress else {
                fatalError("Address was unable to bind.")
            }
            
            (ZenIoC.shared.resolve() as Router).addDefaultPage()

            let log = "☯️ ZenNIO started on https://\(localAddress.ipAddress!):\(localAddress.port!) with \(numOfThreads) threads"
            (ZenIoC.shared.resolve() as Logger).info(Logger.Message(stringLiteral: log))

            try await server.executeThenClose { inbound in
                for try await _ in inbound {
                    // child channels are handled by the configured pipeline handlers
                }
            }
        } catch {
            try? await threadPool?.shutdownGracefully()
            try? await eventLoopGroup.shutdownGracefully()
            throw error
        }
        
        try? await threadPool?.shutdownGracefully()
        try? await eventLoopGroup.shutdownGracefully()
    }
}

// HTTP2

final class ErrorHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = Never
    
    func errorCaught(context: ChannelHandlerContext, error: Error) {
        print("Server received error: \(error)")
        context.close(promise: nil)
    }
}

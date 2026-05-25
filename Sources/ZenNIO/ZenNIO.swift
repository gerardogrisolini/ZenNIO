//
//  ZenNIO.swift
//  ZenNIO
//
//  Created by admin on 20/12/2018.
//

import Dispatch
@preconcurrency import NIO
@preconcurrency import NIOHTTP1
import Logging

final class UnsafeErrorHandlerBox: @unchecked Sendable {
    let value: ErrorHandler?
    
    init(_ value: ErrorHandler?) {
        self.value = value
    }
}

public class ZenNIO: @unchecked Sendable {
    public var logger: Logger
    public let port: Int
    public let host: String
    public let numOfThreads: Int
    public let eventLoopGroup: EventLoopGroup
    public var fileIO: NonBlockingFileIO? = nil
    public var threadPool: NIOThreadPool? = nil
    public var channel: Channel?
    public var errorHandler: ErrorHandler? = nil

    public nonisolated(unsafe) static var http: HttpProtocol = .v1
    public nonisolated(unsafe) static var htdocsPath: String = ""
    nonisolated(unsafe) static var cors = false
    nonisolated(unsafe) static var session = false
    
    public init(
        host: String = "::1",
        port: Int = 8888,
        numberOfThreads: Int = System.coreCount,
        router: Router = Router(),
        logs: [Target] = [.console]
    ) {
        numOfThreads = numberOfThreads
        eventLoopGroup = MultiThreadedEventLoopGroup(numberOfThreads: numOfThreads)
        LoggingSystem.bootstrap(targets: logs)

        self.host = host
        self.port = port
        self.logger = .init(label: "ZenNIO")

        ZenIoC.shared.register { self.logger as Logger }
        ZenIoC.shared.register { router as Router }
    }
    
    deinit {
        stop()
    }
    
    public func addDocs(_ path: String = "webroot") {
        ZenNIO.htdocsPath = path
        threadPool = NIOThreadPool(numberOfThreads: numOfThreads)
        threadPool!.start()
        fileIO = NonBlockingFileIO(threadPool: threadPool!)
    }
    
    public func addSession() {
        ZenNIO.session = true
    }
    
    public func addCORS() {
        ZenNIO.cors = true
    }

    public func addError(handler: @escaping ErrorHandler) {
        errorHandler = handler
    }

    public func addAuthentication(handler: @escaping Login) {
        addSession()
        ZenIoC.shared.register { HtmlProvider() as HtmlProtocol }
        Authentication(handler: handler).makeRoutesAndHandlers()
    }
    
    public func addAuthentication(asyncHandler: @escaping AsyncLogin) {
        addAuthentication { [eventLoopGroup] username, password in
            let promise = eventLoopGroup.next().makePromise(of: String.self)
            Task {
                do {
                    promise.succeed(try await asyncHandler(username, password))
                } catch {
                    promise.fail(error)
                }
            }
            return promise.futureResult
        }
    }
    
    public func setFilter(_ value: Bool, methods: [HTTPMethod], url: String) {
        (ZenIoC.shared.resolve() as Router).setFilter(value, methods: methods, url: url)
    }
    
//    public func runSignal() {
//        signal(SIGINT, SIG_IGN)
//        let s = DispatchSource.makeSignalSource(signal: SIGINT)
//        s.setEventHandler {
//            self.stop()
//        }
//        s.resume()
//    }

    public func start() throws {
        defer {
            try! threadPool?.syncShutdownGracefully()
            try! eventLoopGroup.syncShutdownGracefully()
        }

        let bootstrap = ServerBootstrap(group: eventLoopGroup)
            // Specify backlog and enable SO_REUSEADDR for the server itself
            .serverChannelOption(ChannelOptions.backlog, value: 256)
            .serverChannelOption(ChannelOptions.socket(SocketOptionLevel(SOL_SOCKET), SO_REUSEADDR), value: 1)
            // Set the handlers that are applied to the accepted Channels
            .childChannelInitializer { channel in
                return channel.pipeline.configureHTTPServerPipeline(withErrorHandling: true).flatMap { () -> EventLoopFuture<Void> in
                    channel.pipeline.addHandlers([
                        //NIOHTTPRequestDecompressor(limit: .none),
                        HttpResponseCompressor(),
                        ServerHandler(fileIO: self.fileIO, errorHandler: self.errorHandler)
                    ])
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

        let log = "☯️ ZenNIO started on http://\(localAddress.ipAddress!):\(localAddress.port!) with \(numOfThreads) threads"
        logger.info(Logger.Message(stringLiteral: log))

        // This will never unblock as we don't close the ServerChannel
        try channel?.closeFuture.wait()
        self.channel = nil
    }
    
    public func start() async throws {
        do {
            let fileIO = self.fileIO
            let errorHandler = UnsafeErrorHandlerBox(self.errorHandler)
            let bootstrap = ServerBootstrap(group: eventLoopGroup)
                .serverChannelOption(ChannelOptions.backlog, value: 256)
                .serverChannelOption(ChannelOptions.socket(SocketOptionLevel(SOL_SOCKET), SO_REUSEADDR), value: 1)
                .childChannelOption(ChannelOptions.socket(IPPROTO_TCP, TCP_NODELAY), value: 1)
                .childChannelOption(ChannelOptions.socket(SocketOptionLevel(SOL_SOCKET), SO_REUSEADDR), value: 1)
                .childChannelOption(ChannelOptions.maxMessagesPerRead, value: 1)
                .childChannelOption(ChannelOptions.allowRemoteHalfClosure, value: true)
            
            let server: NIOAsyncChannel<Channel, Never> = try await bootstrap.bind(host: host, port: port) { channel in
                channel.pipeline.configureHTTPServerPipeline(withErrorHandling: true).flatMap { () -> EventLoopFuture<Channel> in
                    channel.pipeline.addHandlers([
                        HttpResponseCompressor(),
                        ServerHandler(fileIO: fileIO, errorHandler: errorHandler.value)
                    ]).map {
                        channel
                    }
                }
            }
            channel = server.channel
            
            guard let channel, let localAddress = channel.localAddress else {
                fatalError("Address was unable to bind.")
            }
            
            (ZenIoC.shared.resolve() as Router).addDefaultPage()

            let log = "☯️ ZenNIO started on http://\(localAddress.ipAddress!):\(localAddress.port!) with \(numOfThreads) threads"
            logger.info(Logger.Message(stringLiteral: log))

            try await server.executeThenClose { inbound in
                for try await _ in inbound {
                    // child channels are handled by the configured pipeline handlers
                }
            }
            self.channel = nil
        } catch {
            self.channel = nil
            try? await threadPool?.shutdownGracefully()
            try? await eventLoopGroup.shutdownGracefully()
            throw error
        }
        
        try? await threadPool?.shutdownGracefully()
        try? await eventLoopGroup.shutdownGracefully()
    }
    
    public func stop() {
        guard let channel else {
            return
        }
        self.channel = nil
        channel.flush()
        channel.close().whenComplete({ result in
            let log = "☯️ ZenNIO terminated"
            self.logger.info(Logger.Message(stringLiteral: log))
        })
    }
    
    public func stop() async throws {
        guard let channel else {
            return
        }
        self.channel = nil
        channel.flush()
        try await channel.close().get()
        let log = "☯️ ZenNIO terminated"
        logger.info(Logger.Message(stringLiteral: log))
    }
}

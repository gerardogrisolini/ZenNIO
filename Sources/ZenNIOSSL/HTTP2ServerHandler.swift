//
//  HTTP2ServerHandler.swift
//  ZenNIOH2
//
//  Created by Gerardo Grisolini on 20/05/2019.
//

@preconcurrency import NIO
import NIOHTTP1
import NIOHTTP2
import ZenNIO

public class HTTP2ServerHandler: ServerHandler, @unchecked Sendable {        
    override public func processResponse(ctx: ChannelHandlerContext, response: HttpResponse) {
        let loopBoundContext = NIOLoopBound(ctx, eventLoop: ctx.eventLoop)
        ctx.channel.getOption(HTTP2StreamChannelOptions.streamID).flatMap { streamID -> EventLoopFuture<Void> in
            let context = loopBoundContext.value
            var head = HTTPResponseHead(version: .init(major: 2, minor: 0), status: response.status)
            head.headers.add(name: "x-stream-id", value: String(Int(streamID)))
            for header in response.headers {
                head.headers.add(name: header.name.lowercased(), value: header.value)
            }
            context.write(self.wrapOutboundOut(.head(head)), promise: nil)
            context.write(self.wrapOutboundOut(.body(.byteBuffer(response.body))), promise: nil)
            self.state.responseComplete()
            return context.writeAndFlush(self.wrapOutboundOut(.end(nil)))
        }.whenComplete { _ in
            let context = loopBoundContext.value
            context.close(promise: nil)
        }
    }
    
    override public func responseHead(request: HTTPRequestHead, fileRegion region: FileRegion, contentType: String) -> HTTPResponseHead {
        var head = HTTPResponseHead(version: .init(major: 2, minor: 0), status: .ok)
        head.headers.add(name: "content-length", value: "\(region.endIndex)")
        head.headers.add(name: "content-type", value: contentType)
        return head
    }
}

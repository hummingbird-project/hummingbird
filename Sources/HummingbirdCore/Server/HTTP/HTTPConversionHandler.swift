//
// This source file is part of the Hummingbird server framework project
// Copyright (c) the Hummingbird authors
//
// See LICENSE.txt for license information
// SPDX-License-Identifier: Apache-2.0
//

import DequeModule
import NIOCore
import NIOHTTP1

/// Converts requests from HTTP 1.0 1.1 and converts responses from 1.1 to 1.0.
///
/// The handler keeps a record of the http version so requests that were converted from 1.0
/// will have their responses coverted from 1.1 to 1.0
@available(hummingbird 2.0, *)
final class HTTPConversionHandler: ChannelDuplexHandler, RemovableChannelHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias InboundOut = HTTPServerRequestPart
    typealias OutboundIn = HTTPServerResponsePart
    typealias OutboundOut = HTTPServerResponsePart

    var httpVersions: Deque<HTTPVersion>
    var closeOnEnd: Bool

    init() {
        self.httpVersions = .init()
        self.closeOnEnd = false
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let part = unwrapInboundIn(data)
        if case .head(var head) = part {
            httpVersions.append(head.version)
            // an HTTP 1.0 request without a keep alive should have `connection: close`
            // header added
            if head.version == .http1_0, !head.isKeepAlive {
                head.headers.add(name: "connection", value: "close")
            }
        }
        context.fireChannelRead(data)
    }

    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        let part = unwrapOutboundIn(data)
        switch part {
        case .head(var head):
            guard let version = httpVersions.popFirst() else {
                preconditionFailure("Cannot be writing a response without having received a request")
            }
            head.version = version
            // An HTTP 1.0 request without a content-length header should have a
            // `connection: close` header attached and the connection should be
            // closed once we have finished writing it
            if version == .http1_0, head.headers["content-length"].isEmpty {
                head.headers.add(name: "connection", value: "close")
                self.closeOnEnd = true
            }
            context.write(wrapOutboundOut(.head(head)), promise: promise)
        case .body:
            context.write(data, promise: promise)
        case .end:
            context.writeAndFlush(data, promise: promise)
            if closeOnEnd {
                context.close(promise: nil)
            }
        }
    }
}

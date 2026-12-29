//
// This source file is part of the Hummingbird server framework project
// Copyright (c) the Hummingbird authors
//
// See LICENSE.txt for license information
// SPDX-License-Identifier: Apache-2.0
//

import AsyncAlgorithms
import Atomics
import HTTPTypes
import HummingbirdCore
import HummingbirdTesting
import Logging
import NIOCore
import NIOHTTPTypes
import NIOPosix
import ServiceLifecycle
import Testing
import UnixSignals

#if canImport(Network)
import NIOTransportServices
#endif

@Suite("HummingbirdCoreTests", .serialized)
struct HummingbirdCoreTests {
    static let eventLoopGroup: any EventLoopGroup = {
        #if os(iOS)
        NIOTSEventLoopGroup.singleton
        #else
        MultiThreadedEventLoopGroup.singleton
        #endif
    }()

    static func randomBuffer(size: Int) -> ByteBuffer {
        var data = [UInt8](repeating: 0, count: size)
        data = data.map { _ in UInt8.random(in: 0...255) }
        return ByteBufferAllocator().buffer(bytes: data)
    }

    @Test func testConnect() async throws {
        try await testServer(
            responder: helloResponder,
            httpChannelSetup: .http1(),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function)
        ) { client in
            let response = try await client.get("/")
            var body = try #require(response.body)
            #expect(body.readString(length: body.readableBytes) == "Hello")
        }
    }

    @Test func testMultipleRequests() async throws {
        try await testServer(
            responder: helloResponder,
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function)
        ) { client in
            for _ in 0..<10 {
                let response = try await client.post("/", body: ByteBuffer(string: "Hello"))
                var body = try #require(response.body)
                #expect(body.readString(length: body.readableBytes) == "Hello")
            }
        }
    }

    @Test func testMultipleConnections() async throws {
        try await testServer(
            responder: helloResponder,
            httpChannelSetup: .http1(),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function)
        ) { port in
            try await withThrowingTaskGroup(of: Void.self) { group in
                for _ in 0..<100 {
                    group.addTask {
                        let client = TestClient(
                            host: "localhost",
                            port: port,
                            configuration: .init()
                        )
                        client.connect()
                        let response = try await client.post("/", body: ByteBuffer(string: "Hello"))
                        var body = try #require(response.body)
                        #expect(body.readString(length: body.readableBytes) == "Hello")
                        try await client.close()
                    }
                }
                try await group.waitForAll()
            }
        }
    }

    @Test func testMaxConnections() async throws {
        final class TestMaximumAvailableConnections: AvailableConnectionsDelegate, @unchecked Sendable {
            let maxConnections: Int
            var connectionCount: Int
            var maxConnectionCountRecorded: Int

            init(_ maxConnections: Int) {
                self.maxConnections = maxConnections
                self.maxConnectionCountRecorded = 0
                self.connectionCount = 0
            }

            func connectionOpened() {
                self.connectionCount += 1
                self.maxConnectionCountRecorded = max(self.connectionCount, self.maxConnectionCountRecorded)
            }

            func connectionClosed() {
                self.connectionCount -= 1
            }

            func isAcceptingNewConnections() -> Bool {
                self.connectionCount < self.maxConnections
            }
        }
        /// Basic responder that waits 10 milliseconds and returns "Hello" in body
        @Sendable func helloResponder(to request: Request, responseWriter: consuming ResponseWriter, channel: any Channel) async throws {
            try? await Task.sleep(for: .milliseconds(10))
            let responseBody = channel.allocator.buffer(string: "Hello")
            var bodyWriter = try await responseWriter.writeHead(.init(status: .ok))
            try await bodyWriter.write(responseBody)
            try await bodyWriter.finish(nil)
        }
        let availableConnectionsDelegate = TestMaximumAvailableConnections(10)
        try await testServer(
            responder: helloResponder,
            httpChannelSetup: .http1(),
            configuration: .init(address: .hostname(port: 0), availableConnectionsDelegate: availableConnectionsDelegate),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function)
        ) { port in
            try await withThrowingTaskGroup(of: Void.self) { group in
                for _ in 0..<100 {
                    group.addTask {
                        let client = TestClient(
                            host: "localhost",
                            port: port,
                            configuration: .init()
                        )
                        client.connect()
                        let response = try await client.post("/", body: ByteBuffer(string: "Hello"))
                        var body = try #require(response.body)
                        #expect(body.readString(length: body.readableBytes) == "Hello")
                        try await client.close()
                    }
                }
                try await group.waitForAll()
            }
        }
        // connections are read 4 at a time, so max count can be slightly higher
        #expect(availableConnectionsDelegate.maxConnectionCountRecorded < 14)
    }

    @Test func testConsumeBody() async throws {
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                let buffer: ByteBuffer
                do {
                    buffer = try await request.body.collect(upTo: .max)
                } catch {
                    try await responseWriter.writeResponse(.init(status: .contentTooLarge))
                    return
                }
                var bodyWriter = try await responseWriter.writeHead(.init(status: .ok))
                try await bodyWriter.write(buffer)
                try await bodyWriter.finish(nil)
            },
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function),
            test: { client in
                let buffer = Self.randomBuffer(size: 1_140_000)
                let response = try await client.post("/", body: buffer)
                let body = try #require(response.body)
                #expect(body == buffer)
            }
        )
    }

    @Test func testWriteBody() async throws {
        try await testServer(
            responder: { (_, responseWriter: consuming ResponseWriter, _) in
                let buffer = Self.randomBuffer(size: 1_140_000)
                var bodyWriter = try await responseWriter.writeHead(.init(status: .ok))
                try await bodyWriter.write(buffer)
                try await bodyWriter.finish(nil)
            },
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function),
            test: { client in
                let response = try await client.get("/")
                let body = try #require(response.body)
                #expect(body.readableBytes == 1_140_000)
            }
        )
    }

    @Test func testWriteLargeBodyAndClose() async throws {
        try await testServer(
            responder: { (_, responseWriter: consuming ResponseWriter, _) in
                let buffer = Self.randomBuffer(size: 1_140_000)
                var bodyWriter = try await responseWriter.writeHead(.init(status: .ok))
                try await bodyWriter.write(buffer)
                try await bodyWriter.finish(nil)
            },
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function),
            test: { client in
                let response = try await client.get("/", headers: [.connection: "close"])
                let body = try #require(response.body)
                #expect(body.readableBytes == 1_140_000)
            }
        )
    }

    @Test func testStreamBody() async throws {
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                var bodyWriter = try await responseWriter.writeHead(.init(status: .ok))
                try await bodyWriter.write(request.body)
                try await bodyWriter.finish(nil)
            },
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function),
            test: { client in
                let buffer = Self.randomBuffer(size: 1_140_000)
                let response = try await client.post("/", body: buffer)
                let body = try #require(response.body)
                #expect(body == buffer)
            }
        )
    }

    @Test func testStreamBodyWriteSlow() async throws {
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                var bodyWriter = try await responseWriter.writeHead(.init(status: .ok))
                try await bodyWriter.write(request.body.delayed())
                try await bodyWriter.finish(nil)
            },
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function),
            test: { client in
                let buffer = Self.randomBuffer(size: 1_140_000)
                let response = try await client.post("/", body: buffer)
                let body = try #require(response.body)
                #expect(body == buffer)
            }
        )
    }

    @Test func testStreamBodySlowStream() async throws {
        /// channel handler that delays the sending of data
        class SlowInputChannelHandler: ChannelOutboundHandler, RemovableChannelHandler {
            public typealias OutboundIn = Never
            public typealias OutboundOut = HTTPResponsePart

            func read(context: ChannelHandlerContext) {
                let loopBoundContext = NIOLoopBound(context, eventLoop: context.eventLoop)
                context.eventLoop.scheduleTask(in: .milliseconds(Int64.random(in: 5..<50))) {
                    loopBoundContext.value.read()
                }
            }
        }
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                var bodyWriter = try await responseWriter.writeHead(.init(status: .ok))
                try await bodyWriter.write(request.body.delayed())
                try await bodyWriter.finish(nil)
            },
            httpChannelSetup: .http1(configuration: .init(additionalChannelHandlers: [SlowInputChannelHandler()])),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function),
            test: { client in
                let buffer = Self.randomBuffer(size: 1_140_000)
                let response = try await client.post("/", body: buffer)
                let body = try #require(response.body)
                #expect(body == buffer)
            }
        )
    }

    @Test func testTrailerHeaders() async throws {
        try await testServer(
            responder: { (_, responseWriter: consuming ResponseWriter, _) in
                let bodyWriter = try await responseWriter.writeHead(.init(status: .ok))
                try await bodyWriter.finish([.contentType: "text"])
            },
            httpChannelSetup: .http1(),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function),
            test: { client in
                let response = try await client.get("/")
                #expect(response.trailerHeaders?[.contentType] == "text")
            }
        )
    }

    @Test func testChannelHandlerErrorPropagation() async throws {
        struct TestChannelHandlerError: Error {}
        class CreateErrorHandler: ChannelInboundHandler, RemovableChannelHandler {
            typealias InboundIn = HTTPRequestPart

            var seen: Bool = false
            func channelRead(context: ChannelHandlerContext, data: NIOAny) {
                if case .body = self.unwrapInboundIn(data) {
                    context.fireErrorCaught(TestChannelHandlerError())
                }
                context.fireChannelRead(data)
            }
        }
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                do {
                    _ = try await request.body.collect(upTo: .max)
                } catch is TestChannelHandlerError {
                    try await responseWriter.writeResponse(.init(status: .unavailableForLegalReasons))
                    return
                } catch {
                    try await responseWriter.writeResponse(.init(status: .contentTooLarge))
                    return
                }
                try await responseWriter.writeResponse(.init(status: .ok))
            },
            httpChannelSetup: .http1(configuration: .init(additionalChannelHandlers: [CreateErrorHandler()])),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function),
            test: { client in
                let buffer = Self.randomBuffer(size: 32)
                let response = try await client.post("/", body: buffer)
                #expect(response.status == .unavailableForLegalReasons)
            }
        )
    }

    @Test func testDropRequestBody() async throws {
        try await testServer(
            responder: { (_, responseWriter: consuming ResponseWriter, _) in
                // ignore request body
                try await responseWriter.writeResponse(.init(status: .accepted))
            },
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function),
            test: { client in
                let buffer = Self.randomBuffer(size: 16384)
                let response = try await client.post("/", body: buffer)
                #expect(response.status == .accepted)
                let response2 = try await client.post("/", body: buffer)
                #expect(response2.status == .accepted)
            }
        )
    }

    /// test server closes connection if "connection" header is set to "close"
    @Test func testConnectionClose() async throws {
        try await testServer(
            responder: helloResponder,
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function),
            test: { client in
                try await withTimeout(.seconds(5)) {
                    _ = try await client.get("/", headers: [.connection: "close"])
                    let channel = try await client.channelPromise.futureResult.get()
                    try await channel.closeFuture.get()
                }
            }
        )
    }

    /// test server closes connection whatever the case of "close", and when it is one of several options
    @Test(arguments: [
        HTTPFields([HTTPField(name: .connection, value: "Close")]),
        HTTPFields([HTTPField(name: .connection, value: "CLOSE")]),
        HTTPFields([HTTPField(name: .connection, value: "keep-alive, close")]),
        HTTPFields([HTTPField(name: .connection, value: "keep-alive"), HTTPField(name: .connection, value: "close")]),
    ])
    func testConnectionCloseOption(headers: HTTPFields) async throws {
        try await testServer(
            responder: helloResponder,
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function),
            test: { client in
                try await withTimeout(.seconds(5)) {
                    _ = try await client.get("/", headers: headers)
                    let channel = try await client.channelPromise.futureResult.get()
                    try await channel.closeFuture.get()
                }
            }
        )
    }

    /// Test idle handler kicks in if request is never finished
    @Test func testUnfinishedReadIdleHandler() async throws {
        /// Channel Handler for serializing request header and data
        final class HTTPServerIncompleteRequest: ChannelInboundHandler, RemovableChannelHandler {
            typealias InboundIn = HTTPRequestPart
            typealias InboundOut = HTTPRequestPart

            func channelRead(context: ChannelHandlerContext, data: NIOAny) {
                let part = self.unwrapInboundIn(data)
                switch part {
                case .end:
                    break
                default:
                    context.fireChannelRead(data)
                }
            }
        }
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                do {
                    _ = try await request.body.collect(upTo: .max)
                } catch {
                    try await responseWriter.writeResponse(.init(status: .contentTooLarge))
                    return
                }
                try await responseWriter.writeResponse(.init(status: .ok))
            },
            httpChannelSetup: .http1(
                configuration: .init(
                    additionalChannelHandlers: [HTTPServerIncompleteRequest()],
                    idleTimeout: .seconds(1)
                )
            ),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function),
            test: { client in
                try await withTimeout(.seconds(5)) {
                    do {
                        _ = try await client.get("/", headers: [.connection: "keep-alive"])
                    } catch TestClient.Error.connectionClosing {
                    } catch ChannelError.ioOnClosedChannel {
                    }
                }
            }
        )
    }

    /// Test idle handler kicks in if head is never sent after opening connection
    @Test func testUninitiatedReadIdleHandler() async throws {
        /// Channel Handler for serializing request header and data
        final class HTTPServerIncompleteRequest: ChannelInboundHandler, RemovableChannelHandler {
            typealias InboundIn = HTTPRequestPart
            typealias InboundOut = HTTPRequestPart

            func channelRead(context: ChannelHandlerContext, data: NIOAny) {}
        }
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                do {
                    _ = try await request.body.collect(upTo: .max)
                } catch {
                    try await responseWriter.writeResponse(.init(status: .contentTooLarge))
                    return
                }
                try await responseWriter.writeResponse(.init(status: .ok))
            },
            httpChannelSetup: .http1(
                configuration: .init(
                    additionalChannelHandlers: [HTTPServerIncompleteRequest()],
                    idleTimeout: .seconds(1)
                )
            ),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function),
            test: { client in
                try await withTimeout(.seconds(5)) {
                    do {
                        _ = try await client.get("/", headers: [.connection: "keep-alive"])
                    } catch TestClient.Error.connectionClosing {
                    } catch ChannelError.ioOnClosedChannel {
                    }
                }
            }
        )
    }

    @Test func testLeftOpenReadIdleHandler() async throws {
        /// Channel Handler for serializing request header and data
        final class HTTPServerIncompleteRequest: ChannelInboundHandler, RemovableChannelHandler {
            typealias InboundIn = HTTPRequestPart
            typealias InboundOut = HTTPRequestPart
            var readOneRequest = false
            func channelRead(context: ChannelHandlerContext, data: NIOAny) {
                let part = self.unwrapInboundIn(data)
                if !self.readOneRequest {
                    context.fireChannelRead(data)
                }
                if case .end = part {
                    self.readOneRequest = true
                }
            }
        }
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                do {
                    _ = try await request.body.collect(upTo: .max)
                } catch {
                    try await responseWriter.writeResponse(.init(status: .contentTooLarge))
                    return
                }
                try await responseWriter.writeResponse(.init(status: .ok))
            },
            httpChannelSetup: .http1(
                configuration: .init(
                    additionalChannelHandlers: [HTTPServerIncompleteRequest()],
                    idleTimeout: .seconds(3)
                )
            ),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function),
            test: { client in
                try await withTimeout(.seconds(15)) {
                    _ = try await client.get("/", headers: [.connection: "keep-alive"])
                    let channel = try await client.channelPromise.futureResult.get()
                    try await channel.closeFuture.get()
                }
            }
        )
    }

    @Test func testChildChannelGracefulShutdown() async throws {
        let handlerPromise = Promise<Void>()

        try await withThrowingTaskGroup(of: Void.self) { group in
            let portPromise = Promise<Int>()
            let logger = Logger(label: #function)
            let server = try HTTPServerBuilder.http1().buildServer(
                configuration: .init(address: .hostname(port: 0)),
                eventLoopGroup: Self.eventLoopGroup,
                logger: logger
            ) { (request, responseWriter: consuming ResponseWriter, _) in
                await handlerPromise.complete(())
                try? await Task.sleep(for: .milliseconds(500))
                var bodyWriter = try await responseWriter.writeHead(.init(status: .ok))
                try await bodyWriter.write(request.body.delayed())
                try await bodyWriter.finish(nil)
            } onServerRunning: {
                await portPromise.complete($0.localAddress!.port!)
            }

            let serviceGroup = ServiceGroup(
                configuration: .init(
                    services: [server],
                    gracefulShutdownSignals: [.sigterm, .sigint],
                    logger: logger
                )
            )
            group.addTask {
                try await serviceGroup.run()
            }
            let client = await TestClient(
                host: "localhost",
                port: portPromise.wait(),
                configuration: .init()
            )
            group.addTask {
                client.connect()
                await #expect(throws: Never.self) {
                    let response = try await client.get("/")
                    #expect(response.status == .ok)
                }
            }
            // wait until we are sure handler has been called
            await handlerPromise.wait()
            // trigger graceful shutdown
            await serviceGroup.triggerGracefulShutdown()
            try await group.waitForAll()
        }
    }

    /// Test running withInboundCloseHandler
    @Test func testWithCloseInboundHandler() async throws {
        let handlerPromise = Promise<Void>()
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                await handlerPromise.complete(())
                var bodyWriter = try await responseWriter.writeHead(.init(status: .ok))
                let finished = ManagedAtomic(false)
                try await request.body.withInboundCloseHandler {
                    while true {
                        do {
                            if finished.load(ordering: .relaxed) {
                                break
                            }
                            try await Task.sleep(for: .milliseconds(300))
                            try await bodyWriter.write(ByteBuffer(string: "Hello"))
                        } catch {
                            throw error
                        }
                    }
                } onInboundClosed: {
                    finished.store(true, ordering: .relaxed)
                }
                try await bodyWriter.finish(nil)
            },
            httpChannelSetup: .http1(),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function)
        ) { client in
            try await client.executeAndDontWaitForResponse(.init("/", method: .post, body: ByteBuffer(repeating: 1, count: 150_000)))
            await handlerPromise.wait()
            try await client.close()
        }
    }

    /// Test running cancel on inbound close actually cancels on inbound closure
    @Test func testWithCancelOnCloseInbound() async throws {
        let handlerPromise = Promise<Void>()
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                await handlerPromise.complete(())
                var bodyWriter = try await responseWriter.writeHead(.init(status: .ok))
                try await request.body.withCancellationOnInboundClose {
                    _ = await #expect(throws: CancellationError.self) {
                        for _ in 0..<50 {
                            do {
                                try Task.checkCancellation()
                                try await Task.sleep(for: .seconds(1))
                                try await bodyWriter.write(ByteBuffer(string: "Hello"))
                            } catch {
                                throw error
                            }
                        }
                    }
                }
                try await bodyWriter.finish(nil)
            },
            httpChannelSetup: .http1(),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function)
        ) { client in
            try await client.executeAndDontWaitForResponse(.init("/", method: .post, body: ByteBuffer(repeating: 1, count: 150_000)))
            await handlerPromise.wait()
            try await client.close()
        }
    }

    /// Test running withInboundCloseHandler
    @Test func testWithCloseInboundHandlerAfterCollect() async throws {
        let handlerPromise = Promise<Void>()
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                await handlerPromise.complete(())
                var bodyWriter = try await responseWriter.writeHead(.init(status: .ok))
                var request = request
                _ = try await request.collectBody(upTo: .max)
                let finished = ManagedAtomic(false)
                try await request.body.withInboundCloseHandler {
                    while true {
                        do {
                            if finished.load(ordering: .relaxed) {
                                break
                            }
                            try await Task.sleep(for: .milliseconds(300))
                            try await bodyWriter.write(ByteBuffer(string: "Hello"))
                        } catch {
                            throw error
                        }
                    }
                } onInboundClosed: {
                    finished.store(true, ordering: .relaxed)
                }
                try await bodyWriter.finish(nil)
            },
            httpChannelSetup: .http1(),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function)
        ) { client in
            try await client.executeAndDontWaitForResponse(.init("/", method: .post, body: ByteBuffer(repeating: 1, count: 150_000)))
            await handlerPromise.wait()
            try await client.close()
        }
    }

    /// Test running withInboundCloseHandler with closing input
    @Test func testConsumeWithCloseInboundHandlerWithoutClose() async throws {
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                var bodyWriter = try await responseWriter.writeHead(.init(status: .ok))
                do {
                    try await request.body.consumeWithInboundCloseHandler { body in
                        try await bodyWriter.write(body)
                    } onInboundClosed: {
                    }
                    try await bodyWriter.finish(nil)
                } catch {
                    throw error
                }
            },
            httpChannelSetup: .http1(),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function)
        ) { client in
            let response = try await client.post("/", body: ByteBuffer(string: "Hello"))
            let body = try #require(response.body)
            #expect(String(buffer: body) == "Hello")
        }
    }

    /// Test running withInboundCloseHandler where client closes connection completely
    @Test(.timeLimit(.minutes(1)))
    func testConsumeWithCloseInboundHandlerWriteFail() async throws {
        let handlerPromise = Promise<Void>()
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                await handlerPromise.complete(())
                var bodyWriter = try await responseWriter.writeHead(.init(status: .ok))
                let finished = ManagedAtomic(false)
                try await request.body.consumeWithInboundCloseHandler { body in
                    while true {
                        do {
                            if finished.load(ordering: .relaxed) {
                                break
                            }
                            try await Task.sleep(for: .milliseconds(300))
                            try await bodyWriter.write(ByteBuffer(string: "hello"))
                        } catch {
                            throw error
                        }
                    }
                } onInboundClosed: {
                    finished.store(true, ordering: .relaxed)
                }
                try await bodyWriter.finish(nil)
            },
            httpChannelSetup: .http1(),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function)
        ) { client in
            try await client.executeAndDontWaitForResponse(.init("/", method: .post, body: ByteBuffer(repeating: 0, count: 150_000)))
            await handlerPromise.wait()
            try await client.close(mode: .all)
        }
    }

    /// Test exiting consumeWithInboundCloseHandler if writing to request is stalled due to backpressure
    @Test func testUnfinishedConsumeWithCloseInboundHandlerBackPressure() async throws {
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                try? await request.body.consumeWithInboundCloseHandler { body in
                    for try await _ in body {
                        try await Task.sleep(for: .milliseconds(100))
                        throw CancellationError()
                    }
                } onInboundClosed: {
                }
                try await responseWriter.writeResponse(.init(status: .ok))
            },
            httpChannelSetup: .http1(),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function)
        ) { client in
            _ = try await client.execute(.init("/", method: .post, body: ByteBuffer(repeating: 0, count: 150_000)))
        }
    }

    /// Test running cancel on inbound close without an inbound close
    @Test func testConsumeWithCancelOnCloseInboundWithoutClose() async throws {
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                var bodyWriter = try await responseWriter.writeHead(.init(status: .ok))
                try await request.body.consumeWithCancellationOnInboundClose { body in
                    try await bodyWriter.write(body)
                }
                try await bodyWriter.finish(nil)
            },
            httpChannelSetup: .http1(),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function)
        ) { client in
            let response = try await client.post("/", body: ByteBuffer(string: "Hello"))
            let body = try #require(response.body)
            #expect(String(buffer: body) == "Hello")
        }
    }

    /// Test running cancel on inbound close actually cancels on inbound closure
    @Test func testConsumeWithCancelOnCloseInbound() async throws {
        let handlerPromise = Promise<Void>()
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                await handlerPromise.complete(())
                var bodyWriter = try await responseWriter.writeHead(.init(status: .ok))
                try await request.body.consumeWithCancellationOnInboundClose { body in
                    let body = try await body.collect(upTo: .max)
                    await #expect(throws: CancellationError.self) {
                        for _ in 0..<50 {
                            do {
                                try Task.checkCancellation()
                                try await Task.sleep(for: .seconds(1))
                                try await bodyWriter.write(body)
                            } catch {
                                throw error
                            }
                        }
                    }
                }
                try await bodyWriter.finish(nil)
            },
            httpChannelSetup: .http1(),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function)
        ) { client in
            try await client.executeAndDontWaitForResponse(.init("/", method: .post, body: ByteBuffer(repeating: 1, count: 150_000)))
            await handlerPromise.wait()
            try await client.close()
        }
    }

    /// Test running cancel on inbound close after the request body has been collected cancels on
    /// inbound closure, instead of spinning on the finished request part stream
    @Test(.timeLimit(.minutes(1)))
    func testConsumeWithCancelOnCloseInboundAfterCollect() async throws {
        let (handlerStarted, handlerStartedCont) = AsyncStream.makeStream(of: Void.self)
        try await testServer(
            responder: { (request, responseWriter: consuming ResponseWriter, _) in
                var request = request
                _ = try await request.collectBody(upTo: .max)
                await #expect(throws: CancellationError.self) {
                    try await request.body.consumeWithCancellationOnInboundClose { _ in
                        handlerStartedCont.yield()
                        try await Task.sleep(for: .seconds(60))
                    }
                }
            },
            httpChannelSetup: .http1(),
            configuration: .init(address: .hostname(port: 0)),
            eventLoopGroup: Self.eventLoopGroup,
            logger: Logger(label: #function)
        ) { client in
            try await client.executeAndDontWaitForResponse(.init("/", method: .post, body: ByteBuffer(string: "Hello")))
            var handlerStartedIterator = handlerStarted.makeAsyncIterator()
            await handlerStartedIterator.next()
            try await client.close()
        }
    }
}

struct DelayAsyncSequence<CoreSequence: AsyncSequence>: AsyncSequence {
    typealias Element = CoreSequence.Element
    struct AsyncIterator: AsyncIteratorProtocol {
        var iterator: CoreSequence.AsyncIterator

        mutating func next() async throws -> Element? {
            try await Task.sleep(for: .milliseconds(Int.random(in: 10..<100)))
            return try await self.iterator.next()
        }
    }

    let seq: CoreSequence

    func makeAsyncIterator() -> AsyncIterator {
        .init(iterator: self.seq.makeAsyncIterator())
    }
}

extension DelayAsyncSequence: Sendable where CoreSequence: Sendable {}

extension AsyncSequence {
    func delayed() -> DelayAsyncSequence<Self> {
        .init(seq: self)
    }
}

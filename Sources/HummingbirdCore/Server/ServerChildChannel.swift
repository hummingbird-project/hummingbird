//
// This source file is part of the Hummingbird server framework project
// Copyright (c) the Hummingbird authors
//
// See LICENSE.txt for license information
// SPDX-License-Identifier: Apache-2.0
//

public import Logging
public import NIOCore
public import ServiceLifecycle

/// Protocol for typed server child channel
public protocol ServerChildChannelValue: Sendable {
    /// Child channel that spawned child channel
    var channel: any Channel { get }
}

/// Generic server child channel setup protocol
public protocol ServerChildChannel: Sendable {
    associatedtype Value: ServerChildChannelValue

    /// Setup child channel
    /// - Parameters:
    ///   - channel: Child channel
    ///   - logger: Logger used during setup
    /// - Returns: Object to process input/output on child channel
    func setup(channel: any Channel, logger: Logger) -> EventLoopFuture<Value>

    /// handle messages being passed down the channel pipeline
    /// - Parameters:
    ///   - value: Object to process input/output on child channel
    ///   - logger: Logger to use while processing messages
    func handle(value: Value, logger: Logger) async

    /// Build server from `ServerChildChannel`
    ///
    /// By default this creates a `Server` type which is a standard TCP/IP server
    ///
    /// - Parameters:
    ///   - configuration: Configuration for server
    ///   - onServerRunning: Closure to run once server is up and running
    ///   - eventLoopGroup: EventLoopGroup the server uses
    ///   - logger: Logger used by server
    /// - Returns: Server Service
    func server(
        configuration: ServerConfiguration,
        onServerRunning: (@Sendable (any Channel) async -> Void)?,
        eventLoopGroup: any EventLoopGroup,
        logger: Logger
    ) -> any Service
}

@available(hummingbird 2.0, *)
extension ServerChildChannel {
    /// Build existential ``Server`` from existential `ServerChildChannel`
    ///
    /// - Parameters:
    ///   - configuration: Configuration for server
    ///   - onServerRunning: Closure to run once server is up and running
    ///   - eventLoopGroup: EventLoopGroup the server uses
    ///   - logger: Logger used by server
    /// - Returns: Server Service
    public func server(
        configuration: ServerConfiguration,
        onServerRunning: (@Sendable (any Channel) async -> Void)? = nil,
        eventLoopGroup: any EventLoopGroup,
        logger: Logger
    ) -> any Service {
        Server(
            childChannelSetup: self,
            configuration: configuration,
            onServerRunning: onServerRunning,
            eventLoopGroup: eventLoopGroup,
            logger: logger
        )
    }
}

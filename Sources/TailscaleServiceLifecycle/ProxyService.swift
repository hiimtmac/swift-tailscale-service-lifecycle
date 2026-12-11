// Copyright (c) Tailscale Inc & AUTHORS
// SPDX-License-Identifier: BSD-3-Clause

public import Logging
public import NIOCore
import NIOPosix
public import ServiceLifecycle
@_spi(AdapterSupport) public import Tailscale
@_spi(AdapterSupport) public import TailscaleProxy

/// Owns a local listener and its event loops, never the supplied node.
/// Listener readiness is independent of enrollment: authorize the node before sending requests.
public struct ProxyService: Service {
	/// Owned by the service: run and stopped only through it.
	let proxy: LocalProxy
	private let node: TailscaleNode
	/// Runs `proxy` with the injected clock; public initializers use `ContinuousClock`.
	private let runProxy:
		@Sendable (
			LocalProxy, TailscaleNode, any EventLoopGroup, Logger, @escaping @Sendable (SocketAddress) async -> Void
		) async throws(ProxyError) -> Void
	private let logger: Logger
	private let readiness = ServiceReadiness<ProxyEndpoint>()

	/// An HTTP CONNECT proxy on an IPv4 loopback port. `port` zero, the default,
	/// selects an ephemeral port; the limits are `LocalProxy`'s.
	public init(
		node: TailscaleNode,
		port: UInt16 = 0,
		maximumConnections: Int = 64,
		handshakeTimeout: Duration = .seconds(5),
		dialTimeout: Duration = .seconds(30),
		logger: Logger = .current
	) {
		self.init(
			node: node,
			clock: ContinuousClock(),
			proxy: LocalProxy(
				protocol: .httpConnect,
				maximumConnections: maximumConnections,
				handshakeTimeout: handshakeTimeout,
				dialTimeout: dialTimeout
			),
			port: port,
			logger: logger
		)
	}

	init<C: Clock<Duration>>(
		node: TailscaleNode,
		clock: C,
		proxy: LocalProxy = LocalProxy(protocol: .httpConnect),
		port: UInt16 = 0,
		logger: Logger = .current
	) {
		self.node = node
		runProxy = { proxy, node, loops, logger, onListening throws(ProxyError) in
			try await proxy.run(
				node: node,
				on: loops,
				clock: clock,
				port: port,
				logger: logger,
				onListening: onListening
			)
		}
		self.logger = logger
		self.proxy = proxy
	}

	/// Multiple callers may wait; cancelling one does not withdraw readiness.
	public var endpoint: ProxyEndpoint {
		get async throws(any Error) { try await readiness.value() }
	}

	/// Lower-level socket address for integrations that need NIO directly.
	public func listeningAddress() async throws(any Error) -> SocketAddress {
		let endpoint = try await self.endpoint
		return try SocketAddress(ipAddress: endpoint.host, port: endpoint.port)
	}

	public func run() async throws(any Error) {
		// Claim before installing cancellation handling: a duplicate run cannot stop its owner.
		try await readiness.start()
		do {
			var primary: any Error?
			do {
				try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { loops in
					do {
						async let _: Void = stopWhenRequested()
						// LocalProxy returns normally once cancellation has joined its work.
						try await runProxy(proxy, node, loops, logger) { address in
							if let endpoint = ProxyEndpoint(proxy: proxy, at: address) {
								await readiness.publish(endpoint)
							}
						}
					} catch ProxyError.stopped {
						// Cancellation or graceful shutdown can close the proxy (in
						// stopWhenRequested) before it starts: a clean stop, as when either
						// reaches a running proxy. A proxy stopped by anyone else before run
						// is still a startup failure.
						if !Task.isCancelled, await !readiness.isStopRequested {
							primary = ProxyError.stopped
						}
					} catch {
						// NIO disposal must not replace the initiating failure.
						primary = error
					}
				}
			} catch {
				guard let primary else { throw error }
				logger.info("Event-loop cleanup failed", metadata: ["error": "\(error)"])
				throw primary
			}
			if let primary { throw primary }
			await readiness.finish()
		} catch {
			await readiness.finish(error: error)
			throw error
		}
	}

	private func stopWhenRequested() async {
		do {
			try await gracefulShutdown()
			// Withdraw the endpoint before closing its listener, as HTTPServerService
			// does. Cancellation instead leaves run's own failure for waiters.
			await readiness.requestStop()
		} catch {
			// The reviewed provider throws CancellationError here. Both graceful
			// shutdown and cancellation must close and join the owned listener.
		}
		await proxy.shutdown()
	}
}

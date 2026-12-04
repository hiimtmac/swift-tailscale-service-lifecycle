// Copyright (c) Tailscale Inc & AUTHORS
// SPDX-License-Identifier: BSD-3-Clause

public import ServiceLifecycle
@_spi(AdapterSupport) public import Tailscale

/// Owns one node's run scope. Register before services that depend on the node.
/// Graceful shutdown requests and joins core's orderly stop operation.
public struct NodeService: Service {
	private let node: TailscaleNode

	public init(_ node: TailscaleNode) {
		self.node = node
	}

	public func run() async throws(any Error) {
		let (ownership, claimed) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
		defer { claimed.finish() }
		async let _: Void = stopOnGracefulShutdown(after: ownership)
		do {
			try await node.run(onStarted: { claimed.yield(()) })
		} catch NodeError.cancelled where Task.isCancelled {
			// Core has joined its children. Requested cancellation is normal shutdown.
		}
	}

	private func stopOnGracefulShutdown(after ownership: AsyncStream<Void>) async {
		do {
			try await gracefulShutdown()
		} catch {
			// The reviewed provider throws CancellationError when the run scope
			// ends or fails. A rejected owner must not stop another owner's node.
			return
		}
		for await _ in ownership {
			guard !Task.isCancelled else { return }
			// Publish the stopping phase before cancelling core transports, so
			// late packets use core's existing shutdown policy. Join every child.
			await node.shutdown()
			return
		}
	}
}

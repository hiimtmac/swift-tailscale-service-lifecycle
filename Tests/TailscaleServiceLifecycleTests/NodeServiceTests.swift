// Copyright (c) Tailscale Inc & AUTHORS
// SPDX-License-Identifier: BSD-3-Clause

import ServiceLifecycle
@testable @_spi(TestSupport) import Tailscale
import TailscaleServiceLifecycle
import Testing

@Suite("Node service ownership", .timeLimit(.minutes(1)))
struct NodeServiceTests {
	@Test("A cancelled service joins the node before returning")
	func cancelledBeforeStart() async throws(any Error) {
		let node = try TailscaleNode()
		let service = NodeService(node)
		try await withThrowingTaskGroup(of: Void.self) { group in
			group.cancelAll()
			group.addTask { try await service.run() }
			try await group.waitForAll()
		}
		#expect(await node.state.phase == .stopped)
	}

	@Test("Graceful shutdown stops the node without recording caller cancellation as a failure")
	func gracefulShutdown() async throws(any Error) {
		let node = try TailscaleNode(configuration: .init(controlURL: "http://127.0.0.1:1"))
		try await ServiceGroup.runUntilComplete(services: [
			NodeService(node),
			ClosureService {
				while await node.state.phase != .running {
					try Task.checkCancellation()
					await Task.yield()
				}
			},
		])
		#expect(await node.state.phase == .stopped)
		#expect(await node.state.failure == nil)
	}

	@Test("A rejected second owner cannot stop the active node")
	func duplicateOwner() async throws(any Error) {
		let node = try TailscaleNode()
		let started = ServiceEvents(expected: 1)
		try await withThrowingTaskGroup(of: Void.self) { group in
			defer { group.cancelAll() }
			group.addTask {
				try await node.runForTesting { _ throws(NodeError) in
					await started.started("node")
					let (stream, continuation) = AsyncStream<Void>.makeStream()
					defer { continuation.finish() }
					var iterator = stream.makeAsyncIterator()
					_ = await iterator.next()
				}
			}
			await started.waitUntilStarted()
			await #expect(throws: NodeError.alreadyStarted) {
				try await NodeService(node).run()
			}
			#expect(await node.state.phase == .running)
			await node.shutdown()
			try await group.waitForAll()
		}
		#expect(await node.state.phase == .stopped)
	}
}

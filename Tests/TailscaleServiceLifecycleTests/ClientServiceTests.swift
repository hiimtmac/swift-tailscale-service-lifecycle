// Copyright (c) Tailscale Inc & AUTHORS
// SPDX-License-Identifier: BSD-3-Clause

import ServiceLifecycle
@_spi(TestSupport) import Tailscale
@_spi(AdapterSupport) import TailscaleProxy
@testable import TailscaleServiceLifecycle
import Testing

@Suite("Proxy service ownership", .timeLimit(.minutes(1)))
struct ClientServiceTests {
	@Test("Stopping either proxy leaves its shared node and sibling listener alone")
	func sharedNode() async throws(any Error) {
		let node = try TailscaleNode()
		let first = ProxyService(node: node)
		let second = ProxyService(node: node)
		let control = ClosureService {
			let secondAddress = try await second.listeningAddress()
			try await ServiceGroup.runUntilComplete(services: [
				first,
				ClosureService {
					_ = try await first.listeningAddress()
					await #expect(throws: LifecycleError.alreadyStarted) { try await first.run() }
				},
			])
			#expect(try await second.listeningAddress() == secondAddress)
			#expect(await node.state.phase == .idle)
			await #expect(throws: LifecycleError.stopped) { try await first.listeningAddress() }
		}
		try await ServiceGroup.runUntilComplete(services: [second, control])
		#expect(await node.state.phase == .idle)
	}

	@Test("Requested proxy cancellation joins cleanly before or after readiness", arguments: [false, true])
	func proxyCancellation(waitForReadiness: Bool) async throws(any Error) {
		let node = try TailscaleNode()
		let service = ProxyService(node: node)
		try await withThrowingTaskGroup(of: Void.self) { group in
			if !waitForReadiness { group.cancelAll() }
			group.addTask { try await service.run() }
			if waitForReadiness {
				_ = try await service.listeningAddress()
				group.cancelAll()
			}
			try await group.waitForAll()
		}
		await #expect(throws: LifecycleError.stopped) { try await service.listeningAddress() }
		#expect(await node.state.phase == .idle)
	}

	@Test("Proxy startup failure reaches callers waiting for readiness")
	func proxyStartupFailure() async throws(any Error) {
		let proxy = try ProxyService(node: TailscaleNode())
		await proxy.proxy.shutdown()
		do {
			try await ServiceGroup.runUntilComplete(services: [
				proxy,
				ClosureService {
					_ = try await proxy.listeningAddress()
					Issue.record("A stopped proxy cannot become ready")
				},
			])
			Issue.record("Expected proxy startup failure")
		} catch ProxyError.stopped {
			// Retain the startup error rather than replacing it with cancellation.
		}
		do {
			_ = try await proxy.listeningAddress()
			Issue.record("Late waiter must receive the same failure")
		} catch ProxyError.stopped {
			// Failure remains available to subsequent waiters.
		}
	}
}

// Copyright (c) Tailscale Inc & AUTHORS
// SPDX-License-Identifier: BSD-3-Clause

import ServiceLifecycle
@_spi(LifecycleSupport) @testable import TailscaleServiceLifecycle
import Testing

@Suite("Existing client cleanup", .timeLimit(.minutes(1)))
struct ClientLifetimeTests {
	@Test("Concurrent shutdown joins a single cleanup, including cancelled callers")
	func joinedCleanup() async throws(any Error) {
		let cleanup = CleanupGate()
		let owner = ClientLifetime { try await cleanup.close() }
		try await withThrowingTaskGroup(of: Void.self) { tasks in
			tasks.addTask { try await owner.shutdown() }
			while await cleanup.calls == 0 { try Task.checkCancellation(); await Task.yield() }
			tasks.cancelAll()
			tasks.addTask { try await owner.shutdown() }
			await cleanup.release()
			try await tasks.waitForAll()
		}
		try await owner.shutdown()
		#expect(await cleanup.calls == 1)
		await #expect(throws: LifecycleError.stopped) { try await owner.run() }
	}

	@Test("Cleanup failures remain visible to all shutdown callers")
	func cleanupFailure() async throws(any Error) {
		let owner = ClientLifetime { throw ProbeError.injected }
		await #expect(throws: ProbeError.injected) { try await owner.shutdown() }
		await #expect(throws: ProbeError.injected) { try await owner.shutdown() }
	}

	@Test("A duplicate run cannot close the first owner's resource")
	func duplicateRun() async throws(any Error) {
		let cleanup = CleanupGate()
		await cleanup.release()
		let owner = ClientLifetime { try await cleanup.close() }
		try await withThrowingDiscardingTaskGroup { tasks in
			tasks.addTask { try await owner.run() }
			while await !(owner.isRunning) { try Task.checkCancellation(); await Task.yield() }
			await #expect(throws: LifecycleError.alreadyStarted) { try await owner.run() }
			#expect(await cleanup.calls == 0)
			try await owner.shutdown()
		}
		#expect(await cleanup.calls == 1)
	}
}

private actor CleanupGate {
	private(set) var calls = 0
	private var released = false
	private var waiters: [CheckedContinuation<Void, Never>] = []

	func close() async throws(any Error) {
		calls += 1
		if !released { await withCheckedContinuation { waiters.append($0) } }
	}

	func release() {
		released = true
		for waiter in waiters { waiter.resume() }
		waiters.removeAll()
	}
}

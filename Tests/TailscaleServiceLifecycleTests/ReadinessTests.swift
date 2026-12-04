// Copyright (c) Tailscale Inc & AUTHORS
// SPDX-License-Identifier: BSD-3-Clause

@_spi(LifecycleSupport) @testable import TailscaleServiceLifecycle
import Testing

@Suite("Service readiness", .timeLimit(.minutes(1)))
struct ReadinessTests {
	@Test("Shutdown withdraws readiness immediately and joins even a cancelled caller")
	func joinedStop() async throws(any Error) {
		let state = ServiceReadiness<Int>()
		try await state.start()
		await state.publish(1)
		await withTaskGroup(of: Void.self) { group in
			group.addTask { await state.stop() }
			await state.waitForStop()
			await #expect(throws: LifecycleError.stopped) { try await state.value() }
			group.cancelAll()
			await state.finish()
		}
		await #expect(throws: LifecycleError.stopped) { try await state.value() }
	}

	@Test("Readiness broadcasts to all callers and remains available")
	func broadcast() async throws(any Error) {
		let state = ServiceReadiness<Int>()
		try await state.start()
		try await withThrowingTaskGroup(of: Int.self) { group in
			for _ in 0..<8 { group.addTask { try await state.value() } }
			while await state.waiterCount != 8 { await Task.yield() }
			await state.publish(42)
			for try await value in group { #expect(value == 42) }
		}
		#expect(try await state.value() == 42)
		await state.finish()
		await #expect(throws: LifecycleError.stopped) { try await state.value() }
	}

	@Test("Startup failures reach every waiter without being replaced")
	func failedStartup() async throws(any Error) {
		let state = ServiceReadiness<Int>()
		try await state.start()
		await withTaskGroup(of: Void.self) { group in
			for _ in 0..<8 {
				group.addTask {
					await #expect(throws: ProbeError.injected) { try await state.value() }
				}
			}
			while await state.waiterCount != 8 { await Task.yield() }
			await state.finish(error: ProbeError.injected)
		}
		await #expect(throws: ProbeError.injected) { try await state.value() }
		await #expect(throws: LifecycleError.alreadyStarted) { try await state.start() }
	}

	@Test("Cancelling a waiter leaves other callers and readiness intact")
	func cancelledWaiter() async throws(any Error) {
		let state = ServiceReadiness<Int>()
		try await state.start()
		await withTaskGroup(of: Void.self) { group in
			group.addTask {
				await #expect(throws: CancellationError.self) { try await state.value() }
			}
			while await state.waiterCount != 1 { await Task.yield() }
			group.cancelAll()
		}
		#expect(await state.waiterCount == 0)
		await state.publish(7)
		#expect(try await state.value() == 7)
	}
}

// Copyright (c) Tailscale Inc & AUTHORS
// SPDX-License-Identifier: BSD-3-Clause

import Logging
import ServiceLifecycle
import TailscaleServiceLifecycle
import Testing

// Retained provider contracts and the finite application group policy. Actual
// node/proxy/client ownership is exercised by the adjacent integration suites.
@Suite("Application lifecycle contracts", .timeLimit(.minutes(1)))
struct LifecycleTests {
	@Test("Finite group preserves an initiating error through failing graceful cleanup")
	func finiteFailure() async {
		let events = ServiceEvents(expected: 1)
		let sibling = ClosureService {
			await events.started("sibling")
			try await gracefulShutdown()
			await events.stopped("sibling")
			throw ProbeError.external("cleanup failure")
		}
		let failing = ClosureService {
			await events.waitUntilStarted()
			throw ProbeError.injected
		}
		await #expect(throws: ProbeError.injected) {
			try await ServiceGroup.runUntilComplete(services: [sibling, failing])
		}
		#expect(await events.stops == ["sibling"])
	}

	@Test("All services start without a readiness barrier; graceful shutdown joins in reverse order")
	func shutdownOrder() async throws(ProbeError) {
		let events = ServiceEvents(expected: 3)
		let services = ["node", "proxy", "http"].map { name in
			ClosureService {
				await events.started(name)
				// If the group awaited each service's readiness before starting the
				// next, this barrier could never complete.
				await events.waitUntilStarted()
				try await gracefulShutdown()
				await events.stopped(name)
			}
		}
		let serviceGroup = ServiceGroup(services: services, logger: Logger(label: "lifecycle-integration-proof"))
		do {
			try await withThrowingTaskGroup(of: Void.self) { group in
				defer { group.cancelAll() }
				group.addTask { try await serviceGroup.run() }
				await events.waitUntilStarted()
				await serviceGroup.triggerGracefulShutdown()
				try await group.waitForAll()
			}
		} catch {
			throw .external(String(describing: error))
		}
		#expect(await events.stops == ["http", "proxy", "node"])
	}

	@Test("Failure cancels and joins sibling work while preserving the initiating error")
	func failureJoins() async {
		let events = ServiceEvents(expected: 2)
		let failing = ClosureService {
			await events.started("failing")
			await events.waitUntilStarted()
			throw ProbeError.injected
		}
		let sibling = ClosureService {
			await events.started("sibling")
			do {
				try await gracefulShutdown()
			} catch is CancellationError {
				// Cancellation is the expected group failure response.
			} catch {
				throw ProbeError.external(String(describing: error))
			}
			await events.stopped("sibling")
		}
		let serviceGroup = ServiceGroup(
			services: [sibling, failing],
			logger: Logger(label: "lifecycle-integration-proof")
		)
		do {
			try await serviceGroup.run()
			Issue.record("Expected injected service failure")
		} catch {
			#expect(error as? ProbeError == .injected)
		}
		#expect(await events.stops == ["sibling"])
	}
}

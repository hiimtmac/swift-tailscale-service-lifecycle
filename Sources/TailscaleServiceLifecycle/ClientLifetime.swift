// Copyright (c) Tailscale Inc & AUTHORS
// SPDX-License-Identifier: BSD-3-Clause

import ServiceLifecycle

/// One shutdown owner for an already-created client. Cleanup is joined even if
/// run was never entered, the caller is cancelled, or another caller is closing it.
@_spi(LifecycleSupport) public actor ClientLifetime {
	private enum State {
		case idle
		case running
		case closing
		case closed(any Error?)
	}
	private var state: State = .idle
	private var runClaimed = false
	private var stop: AsyncStream<Void>.Continuation?
	private var joins: [CheckedContinuation<Void, Never>] = []
	private let close: @Sendable () async throws -> Void

	public init(close: @escaping @Sendable () async throws -> Void) {
		self.close = close
	}

	public var isRunning: Bool {
		if case .running = state { return true }
		return false
	}

	public func run() async throws(any Error) {
		guard !runClaimed else { throw LifecycleError.alreadyStarted }
		guard case .idle = state else { throw LifecycleError.stopped }
		runClaimed = true
		state = .running
		let (stream, continuation) = AsyncStream<Void>.makeStream()
		stop = continuation
		await cancelWhenGracefulShutdown {
			for await _ in stream {}
		}
		try await shutdown()
	}

	public func shutdown() async throws(any Error) {
		while true {
			switch state {
			case .closed(let error):
				if let error { throw error }
				return
			case .closing:
				// Checked continuations deliberately join completion under cancellation.
				await withCheckedContinuation { joins.append($0) }
			case .idle, .running:
				state = .closing
				stop?.finish()
				stop = nil
				var failure: any Error?
				do {
					try await close()
				} catch {
					failure = error
				}
				state = .closed(failure)
				for join in joins { join.resume() }
				joins.removeAll()
			}
		}
	}
}

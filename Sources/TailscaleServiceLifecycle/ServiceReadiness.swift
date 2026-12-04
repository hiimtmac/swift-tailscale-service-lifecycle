// Copyright (c) Tailscale Inc & AUTHORS
// SPDX-License-Identifier: BSD-3-Clause

/// Single-use resource lifetime with independent, cancellation-safe readiness waiters.
@_spi(LifecycleSupport) public actor ServiceReadiness<Value: Sendable> {
	public init() {}
	private enum State {
		case waiting
		case ready(Value)
		case stopped(any Error?)
	}
	private var state: State = .waiting
	private var started = false
	private var stopRequested = false
	private var nextID: UInt64 = 0
	private var waiters: [UInt64: AsyncStream<Void>.Continuation] = [:]
	private var joins: [CheckedContinuation<Void, Never>] = []
	var waiterCount: Int { waiters.count }
	/// Whether the owner asked the resource to stop (graceful shutdown or finish).
	var isStopRequested: Bool { stopRequested }

	public func start() throws(LifecycleError) {
		guard !started else { throw .alreadyStarted }
		guard !stopRequested else { throw .stopped }
		started = true
	}

	public func publish(_ value: Value) {
		guard case .waiting = state, !stopRequested else { return }
		state = .ready(value)
		wakeWaiters()
	}

	public func finish(error: any Error? = nil) {
		state = .stopped(error)
		stopRequested = true
		wakeWaiters()
		for waiter in joins { waiter.resume() }
		joins.removeAll()
	}

	public func value() async throws(any Error) -> Value {
		while true {
			try Task.checkCancellation()
			switch state {
			case .stopped(let error): throw error ?? LifecycleError.stopped
			case .ready(let value):
				guard !stopRequested else { throw LifecycleError.stopped }
				return value
			case .waiting:
				guard !stopRequested else { throw LifecycleError.stopped }
				await changed()
			}
		}
	}

	public func requestStop() {
		stopRequested = true
		if !started { state = .stopped(nil) }
		wakeWaiters()
	}

	public func waitForStop() async {
		while !stopRequested, !Task.isCancelled { await changed() }
	}

	/// A cancelled shutdown caller still joins its owner's resource cleanup.
	public func stop() async {
		requestStop()
		if case .stopped = state { return }
		await withCheckedContinuation { joins.append($0) }
	}

	private func changed() async {
		let id = nextID
		nextID += 1
		let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
		waiters[id] = continuation
		var iterator = stream.makeAsyncIterator()
		_ = await iterator.next()
		waiters.removeValue(forKey: id)?.finish()
	}

	private func wakeWaiters() {
		for waiter in waiters.values { waiter.finish() }
		waiters.removeAll()
	}
}

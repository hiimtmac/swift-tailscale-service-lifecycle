// Copyright (c) Tailscale Inc & AUTHORS
// SPDX-License-Identifier: BSD-3-Clause

actor ServiceEvents {
	private var starts: Set<String> = []
	private(set) var stops: [String] = []
	private let expected: Int
	private var waiters: [CheckedContinuation<Void, Never>] = []

	init(expected: Int) {
		self.expected = expected
	}

	func started(_ name: String) {
		starts.insert(name)
		if starts.count == expected {
			for waiter in waiters { waiter.resume() }
			waiters.removeAll()
		}
	}

	func waitUntilStarted() async {
		guard starts.count < expected else { return }
		await withCheckedContinuation { waiters.append($0) }
	}

	func stopped(_ name: String) {
		stops.append(name)
	}
}

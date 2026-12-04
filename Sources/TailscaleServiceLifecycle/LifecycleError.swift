// Copyright (c) Tailscale Inc & AUTHORS
// SPDX-License-Identifier: BSD-3-Clause

/// Failures of a single-use lifecycle adapter.
public enum LifecycleError: Error, Sendable, Equatable {
	case alreadyStarted
	case stopped
}

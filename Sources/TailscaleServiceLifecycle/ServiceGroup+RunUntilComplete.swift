// Copyright (c) Tailscale Inc & AUTHORS
// SPDX-License-Identifier: BSD-3-Clause

public import Logging
public import ServiceLifecycle
public import UnixSignals

extension ServiceGroup {
	/// Run a finite application. A service finishing or failing gracefully stops
	/// the group in reverse registration order and joins every service before return.
	/// Register dependencies first. Startup is concurrent, not a readiness barrier.
	public static func runUntilComplete(
		services: [any Service],
		gracefulShutdownSignals: [UnixSignal] = [],
		logger: Logger = .current
	) async throws(any Error) {
		let group = ServiceGroup(
			configuration: .init(
				services: services.map {
					.init(
						service: $0,
						successTerminationBehavior: .gracefullyShutdownGroup,
						failureTerminationBehavior: .gracefullyShutdownGroup
					)
				},
				gracefulShutdownSignals: gracefulShutdownSignals,
				logger: logger
			)
		)
		try await group.run()
	}
}

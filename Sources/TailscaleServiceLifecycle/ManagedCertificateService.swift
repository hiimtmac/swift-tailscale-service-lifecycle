// Copyright (c) Tailscale Inc & AUTHORS
// SPDX-License-Identifier: BSD-3-Clause

public import ServiceLifecycle
public import TailscaleHTTPS

/// Runs a managed certificate's acquisition and renewal until graceful
/// shutdown. Register it after ``NodeService`` and before the servers that use
/// the certificate: shutdown runs in reverse order, so servers stop accepting
/// handshakes before renewal stops, and renewal stops before the node.
/// Servers wait for the first certificate themselves (`ready()`).
///
/// Graceful shutdown and cancellation end the service normally; an initial
/// acquisition failure, or any other end of management, is thrown, which
/// stops the group. Renewal failures alone do not end it while the current
/// certificate is valid.
public struct ManagedCertificateService: Service {
	private let certificate: ManagedCertificate

	public init(_ certificate: ManagedCertificate) {
		self.certificate = certificate
	}

	public func run() async throws(any Error) {
		try await cancelWhenGracefulShutdown {
			do {
				try await certificate.run()
			} catch ManagedHTTPSError.cancelled where Task.isCancelled {
				// Requested shutdown stopped renewal; it is not a failure.
			}
		}
	}
}

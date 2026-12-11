// Copyright (c) Tailscale Inc & AUTHORS
// SPDX-License-Identifier: BSD-3-Clause

import PlatformFoundation
import ServiceLifecycle
import Tailscale
import TailscaleHTTPS
import TailscaleServiceLifecycle
import Testing

@Suite("Managed certificate service", .timeLimit(.minutes(1)))
struct ManagedCertificateServiceTests {
	@Test("Graceful shutdown ends certificate management normally")
	func gracefulShutdown() async throws(any Error) {
		try await withCertificate { node, certificate in
			// The node never runs, so management waits for its map until shutdown.
			// The closure service finishing shuts the certificate service down.
			try await ServiceGroup.runUntilComplete(services: [
				ManagedCertificateService(certificate),
				ClosureService { try await Task.sleep(for: .milliseconds(100)) },
			])
			await #expect(throws: ManagedHTTPSError.self) { try await certificate.ready() }
		}
	}

	@Test("A management failure is thrown")
	func failure() async throws(any Error) {
		try await withCertificate { node, certificate in
			await node.shutdown()
			await #expect(throws: ManagedHTTPSError.stopped) {
				try await ManagedCertificateService(certificate).run()
			}
		}
	}

	private func withCertificate(
		_ body: (TailscaleNode, ManagedCertificate) async throws(any Error) -> Void
	) async throws(any Error) {
		let directory = FileManager.default.temporaryDirectory
			.appending(path: "certificate-service-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: directory) }
		let node = try TailscaleNode()
		let certificate = try ManagedCertificate(
			node: node,
			hostname: "node.example.ts.net",
			storageDirectory: directory.path
		)
		try await body(node, certificate)
	}
}

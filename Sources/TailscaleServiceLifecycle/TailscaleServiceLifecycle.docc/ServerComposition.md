# Composing servers and shared nodes

Order a node, its listeners and request producers in one service group so that startup waits for readiness and shutdown releases resources in reverse.

## Overview

A server process usually owns one node and several things that depend on it: an HTTP listener, perhaps a gRPC server, a proxy and request producers that call other peers. Service Lifecycle starts them all at once, so readiness must be awaited explicitly, and shuts them down in reverse registration order, so registration order is the dependency order.

## Server and shared-node composition

`HTTPServerService(node:server:on:)` (from `TailscaleHummingbird`) adapts a `TailscaleHummingbird` `HTTPServer` to `Service`. It owns one listener run, its readiness and the requests it accepted; the node and event-loop group stay independently owned.

- Its asynchronous `endpoint` waits for the listener to bind, is shared by any number of waiters, rethrows a startup failure and throws after the service stops. Cancelling a waiter does not stop the service.
- Copies share one lifetime. A rejected duplicate `run()` cannot finish or cancel the active owner's readiness.
- Explicit `shutdown()` withdraws readiness, stops accepting, cancels requests and joins cleanup, even when its caller is cancelled.

Register services in this order:

1. ``NodeService``.
2. ``ManagedCertificateService``, for servers that use a managed certificate.
3. Forwarding or ``ProxyService``.
4. Listeners such as `HTTPServerService`.
5. Request producers.

Producers must await both node enrollment and listener readiness. On shutdown the order reverses: producers stop new work and finish or cancel their finite requests; client owners close their pools; the HTTP listener cancels and joins accepted requests; certificate renewal, forwarding and the node stop. Stopping the certificate before its servers would make them reject new handshakes. Event loops close after their service scopes return.

By default HTTP shutdown cancels; it does not promise to finish arbitrary remote requests after the listener stops. `HTTPServerService(node:server:on:gracefulShutdownTimeout:)` drains instead: idle keep-alive connections close at once, busy ones after their current response, new connections are closed without a response, and whatever is still open when the timeout ends is cancelled. Explicit `shutdown()` always cancels. A producer that must drain its own finite work does so before returning, which keeps the server alive until then.

## Signals and expected cancellation

`../swift-tailscale-hummingbird/Validation/HummingbirdHello` uses this order with SIGINT and SIGTERM. Its application work runs in a child task. After the nested group has joined, the expected `CancellationError` is normalized inside that cancelled task, so the outer signal-handling task exits with status 0. Enrollment cancellation follows the same rule; other errors propagate.

## gRPC in a service group

The gRPC server needs no extra adapter. The example servers in `../swift-tailscale-examples/shared` wrap `GRPCServer.serve()` in Service Lifecycle's `withGracefulShutdownHandler`, whose handler calls `beginGracefulShutdown()` to stop admitting RPCs and drain active ones. A scoped `node.withGRPCClient` already owns its connection and joins it on exit, so it stays inside the request service. No second client owner or unstructured cleanup task is needed.

## Limits

The shared-client workloads prove encrypted composition, but their paths are not independently classified: the Go peer's direct/DERP classification does not apply to Swift-to-Swift HTTP or gRPC traffic. No throughput or Swift/Rust performance result is claimed for composition.

# Composing servers and shared nodes

Order a node, its listeners and request producers in one service group so that startup waits for readiness and shutdown releases resources in reverse.

## Overview

A server process usually owns one node and several things that depend on it: an HTTP listener, perhaps a gRPC server, a proxy and request producers that call other peers. Service Lifecycle starts them all at once, so readiness must be awaited explicitly, and shuts them down in reverse registration order, so registration order is the dependency order.

## Server and shared-node composition

A Hummingbird `Application` is itself a `Service` that runs its own service group. With `TailscaleHummingbird`'s `.tailscale(node:port:)` server, add the node and the other owners below to the application with `addServices(_:)`: the application starts them before its server and, on graceful shutdown, stops the server first. The server's `onListening` callback reports each bound endpoint; the node and event-loop group stay independently owned.

Register services in this order:

1. ``NodeService``.
2. ``ManagedCertificateService``, for servers that use a managed certificate.
3. Forwarding or ``ProxyService``.
4. Listeners such as a Hummingbird `Application`, or its server when the services above are added to it.
5. Request producers.

Producers must await both node enrollment and listener readiness. On shutdown the order reverses: producers stop new work and finish or cancel their finite requests; client owners close their pools; the HTTP listener cancels and joins accepted requests; certificate renewal, forwarding and the node stop. Stopping the certificate before its servers would make them reject new handshakes. Event loops close after their service scopes return.

By default HTTP shutdown cancels; it does not promise to finish arbitrary remote requests after the listener stops. The Hummingbird server's `gracefulShutdownTimeout:` drains instead: idle keep-alive connections close at once, busy ones after their current response, new connections are closed without a response, and whatever is still open when the timeout ends is cancelled. Cancelling the application always cancels at once. A producer that must drain its own finite work does so before returning, which keeps the server alive until then.

## Signals

`../swift-tailscale-hummingbird/Validation/HummingbirdHello` uses this order with SIGINT and SIGTERM: the node is one of its `Application`'s services, and `runService()` shuts the server down before the node. Expected cancellation ends the server without an error; other errors propagate.

## gRPC in a service group

The gRPC server needs no extra adapter. The example servers in `../swift-tailscale-examples/shared` wrap `GRPCServer.serve()` in Service Lifecycle's `withGracefulShutdownHandler`, whose handler calls `beginGracefulShutdown()` to stop admitting RPCs and drain active ones. A scoped `node.withGRPCClient` already owns its connection and joins it on exit, so it stays inside the request service. No second client owner or unstructured cleanup task is needed.

## Limits

The shared-client workloads prove encrypted composition, but their paths are not independently classified: the Go peer's direct/DERP classification does not apply to Swift-to-Swift HTTP or gRPC traffic. No throughput or Swift/Rust performance result is claimed for composition.

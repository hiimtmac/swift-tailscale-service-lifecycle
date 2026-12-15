# Getting started with Service Lifecycle

Select the adapters you need, configure ordinary HTTP clients through a local proxy, and let a service group own their shutdown.

## Overview

Swift Service Lifecycle runs an application as a `ServiceGroup` of `Service` values. The group starts every service concurrently, and on graceful shutdown (for example after a signal) it asks them to stop in reverse registration order and waits for all of them. This product adapts the existing node, local proxy to that model. Core has no dependency on Service Lifecycle. Framework packages own their specific client and listener services.

## Select the package

Use the `TailscaleServiceLifecycle` product from the local `swift-tailscale-service-lifecycle` package. It depends on core (`Tailscale`, `TailscaleProxy` and `TailscaleHTTPS`) and Swift Service Lifecycle, with no Hummingbird or AsyncHTTPClient dependency.

`HTTPClientService` belongs to `TailscaleAsyncHTTPClient`; import that adapter to use it. A Hummingbird `Application` served through `TailscaleHummingbird` is already a `Service`; add these owners to it with `addServices(_:)`. Register node/proxy owners before framework services so reverse-order shutdown joins requests before closing their dependencies.

## Configure ordinary clients

The application's networking layer owns and authorizes a node, runs a `LocalProxy` (or ``ProxyService``) and passes its endpoint to client code. `ProxyEndpoint` is an immutable `Sendable` description of the bound loopback listener, its protocol and its authentication capability. It owns no task, node or socket, copying it does not keep the proxy running, and its description omits credentials.

```swift
// TailscaleAsyncHTTPClient
var configuration = HTTPClient.Configuration()
configuration.proxy = try .tailscale(endpoint)
let client = HTTPClient(configuration: configuration)
```

```swift
// TailscaleURLSession
let configuration = URLSessionConfiguration.ephemeral
try configuration.useTailscaleProxy(endpoint)
let session = URLSession(configuration: configuration)
```

Requests, delegates, pooling, streaming, redirects and TLS stay the providers' own behavior; the configuration helper changes only the proxy settings. An explicit `matchingDomains` keeps the native Apple split-routing option, and the lower-level proxy and address configuration overloads remain available. On Linux, URLSession supports ordinary OS networking, but its embedded proxy configuration throws `platformUnsupported`.

`LocalProxy.endpoint` and ``ProxyService/endpoint`` suspend until the listener is bound, propagate a startup failure and wake on shutdown. Cancelling one waiter does not affect other waiters or the proxy. A bound endpoint does not mean the node is enrolled: authorize the node and wait for its address before sending requests. A stopped or replaced proxy needs a new endpoint and newly configured clients.

## Hand client shutdown to the group

`HTTPClientService(client)` takes an already-created AsyncHTTPClient client and closes it when the group shuts down. Keep using the original client for requests. The service creates no client, proxy or node enrollment.

- Register each client once, and do not shut it down elsewhere.
- `run()` waits for graceful shutdown or cancellation, then closes the client.
- `shutdown()` closes it explicitly, including before `run()`, and joins a concurrent close. Cleanup failures reach the caller, and a cancelled caller still waits for cleanup to finish.
- A second `run()` of the same owner fails with ``LifecycleError/alreadyStarted`` and cannot close the first owner's client.

AHC shutdown cancels requests and joins pool cleanup. The service does not close the node, the proxy or a shared event-loop group.

Own Apple URLSession clients in the application task instead. Use `defer { session.invalidateAndCancel() }` around the request scope and join request tasks before leaving it. URLSession needs no lifecycle wrapper; the lifecycle package has no dependency on FoundationNetworking.

## Own the node and proxy

``NodeService`` runs `TailscaleNode.run()`. On graceful shutdown it calls and joins `node.shutdown()`, which publishes the stopping phase before transports are cancelled. Requested cancellation is a normal return; other failures are thrown. A rejected second runner cannot stop the node's real owner.

``ProxyService`` owns its authenticated loopback listener and a one-thread NIO event-loop group, never the node. A proxy transport error caused by requested cancellation counts as normal completion once the proxy has joined its work; other startup, transport and cleanup errors are failures. Several clients can share one proxy and node.

``ProxyService`` is not generic: `ProxyService(node: node)` uses `ContinuousClock`, and no public API takes a clock argument.

## Run a finite application

`ServiceGroup.runUntilComplete(services:gracefulShutdownSignals:logger:)` runs services where any member finishing or failing shuts the group down in reverse order, joins every service and keeps the initiating failure. Register dependencies before dependents: node, proxy, then request services. Startup is concurrent, so array order is not a readiness barrier; a request service must await enrollment and the proxy endpoint itself. Long-running applications can use the provider's `ServiceGroup` configuration directly. Signal handling is the application's choice.

The AsyncHTTPClient Fetch example (`Validation/AsyncHTTPClientFetch` in `swift-tailscale-async-http-client`) uses an outer group that owns the node, proxy and an application service. That service authorizes the node, awaits the endpoint, builds an ordinary client and runs a nested finite group holding the client's shutdown owner and the request work, so requests finish or are cancelled before the proxy and node stop. Service Lifecycle starts every registered service even when cancellation races with startup, so the client owners still reach their cleanup path. There is no late registration that could silently reject ownership during shutdown.

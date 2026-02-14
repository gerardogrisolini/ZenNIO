# ZenNIO

<img src="https://github.com/gerardogrisolini/ZenRetail/blob/master/Assets/logo.png?raw=true" width="80" alt="ZenRetail - RMS" />

HTTP Server for IoT

- Non-blocking, event-driven architecture built on top of Apple SwiftNIO.
- Written in Swift with a protocol-oriented design.
- Focus on type safety and maintainability.

## Swift 6.2 Port

- Package migrated to `swift-tools-version: 6.2` and Swift language mode 6.
- Async server startup APIs are available (`start() async`, `startSecure(...) async`).
- Server bootstrap async path uses `NIOAsyncChannel`.
- TLS client support added with `NIOSSLClientHandler` via `ZenTLSClient.connect(...)`.

### Linux
```bash
sudo apt install libz-dev
```

### Getting Started

ZenNIO primarily uses SwiftPM as its build tool, so we recommend using that as well. If you want to depend on ZenNIO in your own project, it's as simple as adding a dependencies clause to your Package.swift:
```swift
dependencies: [
    .package(url: "https://github.com/gerardogrisolini/ZenNIO.git", from: "2.5.2")
]
```
and then adding the appropriate ZenNIO module(s) to your target dependencies.


### Make server
```swift
import ZenNIO

let server = ZenNIO()
```

### Webroot with static files
```swift
server.addDocs("/Library/WebServer/Documents")
```

### CORS
```swift
server.addCORS()
```

### Authentication and Filters ( http://localhost:8888/auth )

```swift
server.addAuthentication(asyncHandler: { username, password in
    if username == "admin" && password == "admin" {
        return "uniqueId"
    }
    throw HttpError.unauthorized
})
server.setFilter(true, methods: [.POST], url: "/*")
```

### Make routes and handlers

```swift
let router = ZenIoC.shared.resolve() as Router

router.get("/hello.html") { req, res in
    res.send(html: "<html><body><h1>Hello World!</h1></body></html>")
    res.success()
}

router.get("/hello.txt") { req, res in
    res.send(text: "Hello World!")
    res.success()
}

router.get("/hello/:name") { req, res in
    guard let name: String = req.getParam("name") else {
        return res.failure(.badRequest("parameter name"))
    }

    do {
        let json = [
            "ip": req.clientIp,
            "message": "Hello \(name)!"
        ]
        try res.send(json: json)
        res.success()
    } catch {
        res.failure(.internalError(error.localizedDescription))
    }
}
```

### Start server (sync)

```swift
try server.start()
```

### Start server (async / await)

```swift
try await server.start()
```

### Start server (SSL / HTTP2)

```swift
import ZenNIOSSL

try server.startSecure(
    certFile: "certificate.crt",
    keyFile: "private.pem",
    http: .v2
)
```

### Start secure server (async / await)

```swift
import ZenNIOSSL

try await server.startSecure(
    certFile: "certificate.crt",
    keyFile: "private.pem",
    http: .v2
)
```

### TLS client helper (`NIOSSLClientHandler`)

```swift
import NIO
import ZenNIOSSL

let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
defer { try? group.syncShutdownGracefully() }

let channel = try await ZenTLSClient.connect(
    host: "localhost",
    port: 8888,
    group: group,
    serverHostname: "localhost"
)

try await channel.close()
```

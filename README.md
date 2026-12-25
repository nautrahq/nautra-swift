# NautraKit

Run Linux programs (arm64) inside an iPhone app with [Nautra](https://github.com/nautrahq/nautra), with exactly what you grant them.

```swift
import NautraKit

let box = NautraBox(
    image: .init(layer: tar),                                   // an uncompressed tar, read where it is
    network: .hosts(["api.example.com"]),                       // nothing else can be reached
    storage: .init(directory: kept, guestPath: "/data"),        // the one directory that outlives it
    memoryMiB: 256)

let result = try await box.run(["/bin/hello"])                  // to the end

let process = try box.start(["/bin/shell"])                     // or talk to it
process.write(Data("ls\n".utf8))
for await piece in process.output { … }
```

## What it needs

- **iOS 27.** The kernel waits by JavaScript Promise Integration. WebKit has it in iOS 27.2.1; it does not in iOS 26.5 or macOS 26.3, where a process ends with `NautraError.unsupported`.
- **A window.** Each process runs in a web view of its own, behind the app's window, because WebKit is where an app may run code compiled on the device.
- **Memory.** `memoryMiB` bounds what the programs use, and is taken as they use it. On an iPhone 15, a small waiting program takes 43 MB in all and one that holds 200 MB takes 267 MB. A large program costs more, as its translated code is kept. If the system ends a process, the error is `.endedBySystem`.

## When the app leaves the screen

A process goes on for about 30 seconds, with nothing to set up. For work that a person started and that may take longer, begin a `BackgroundWork`:

```swift
let work = try BackgroundWork(title: "Export", subtitle: "Starting") { process.terminate() }
defer { work.end() }
work.update(subtitle: "Halfway")   // as things happen: the system ends work that seems stuck
```

The system shows it with its progress, and the person can end it there. List `$(PRODUCT_BUNDLE_IDENTIFIER).box.*` under `BGTaskSchedulerPermittedIdentifiers` in Info.plist.

In the background the system gives less processor time, and a program's timers may be up to a second late. If the app was stopped after all, the program goes on from where it was when the app is back, and `onInterruption` says how long that took.

## Where a name may lead

A name you allow is refused if it leads to this device, a private network or any other address that is not public, and `onRefusal` says which address that was. To reach such a host, write its address out: `.init(host: "db.internal", port: 5432, address: "10.0.0.7")`. In the box, `localhost` is the box.

## Tests

They need a device, and your team in `Example/Local.xcconfig` (see `Example/Example.xcconfig`): `Example/test.sh <udid>`. `Example/away.sh` runs a program while another app is in front. `Fixtures/build.sh` rebuilds their image (needs Go).

`Sources/NautraKit/Page` holds Nautra's browser host and its kernel, with changes that are not in Nautra yet. Licensed under Apache-2.0, see `LICENSE` and `NOTICE`.

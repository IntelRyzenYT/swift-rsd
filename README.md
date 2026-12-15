<h1 align="center">SwiftRSD</h1>

<p align="center">A pure Swift implementation of Apple's RSD and RemotePairing protocol for iOS device communication.</p>

---
## Why?

This is primarily designed for [PlayLoader](https://github.com/PlayLoader/PlayLoader/), which runs entirely in Swift Playground, so no projects written in other languages are supported.

## Usage

> [!NOTE]
> **Breaking Changes**
>
> SwiftRSD is gonna face some changes during development. Breaking changes are expected, so if you're looking for a stable API, consider waiting for the next stable release.


Add SwiftRSD to your project using Swift Package Manager:

```swift
.package(url: "https://github.com/IntelRyzenYT/swift-rsd.git", from: "0.1")
```

Then add the required SwiftRSD products to your target's dependencies.

## Modules used:

- [MutexBackport](https://github.com/IntelRyzenYT/MutexBackport) - backport of Mutex for network operations
- [swift-sock](https://github.com/IntelRyzenYT/swift-sock) - userspace TCP stack for connecting to services
- [SRPKit](https://github.com/PlayLoader/SRPKit) - SRP operations for Pair-Setup


## Credits & References

- [minimuxer](https://github.com/SideStore/minimuxer) — Swift reference
- [idevice](https://github.com/jkcoxson/idevice) — one of the main references
- [pymobiledevice3](https://github.com/doronz88/pymobiledevice3) - another one of the main references
- [RPPairing Protocol Specification](https://jkcoxson.com/blog/rppairing-spec) — Protocol documentation and research.


## License

This project is licensed under the AGPL-3.0 LICENSE. See [LICENSE](LICENSE) for more information.

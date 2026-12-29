# Swift Multiplatform Storage

[![License: Apache 2.0](https://img.shields.io/badge/license-Apache_2.0-blue)](LICENSE)
![State: experimental](https://img.shields.io/badge/state-experimental-orange)

Folders, settings, secrets and encrypted files for [Swift Multiplatform](https://github.com/CubanAzcuy/swift-multiplatform) apps, with one API.

> [!WARNING]
> **Vibe coded and highly experimental.** Almost all of this code was written by AI, directed by one person. It is not ready for real products:
> expect bugs, missing parts and changes that break your code without notice.

```swift
import SwiftMultiplatformStorage

let launches = intPreferencesKey("launches")
let folders = try AppDirectories.standard(app: "com.example.myapp")
let settings = try PreferencesStore.open(folders.data + "/settings")
try await settings.edit { $0[launches] = ($0[launches] ?? 0) + 1 }

let secrets = try PlatformStorage.secrets(app: "com.example.myapp")
try await secrets.set(token, for: "token")
```

| | Apple | Android | Linux |
|---|---|---|---|
| Secrets | Keychain | Keystore | **Not encrypted**: a file only this user can read |
| Encrypted files | CryptoKit | Cipher | OpenSSL |
| Settings | Like Jetpack DataStore's Preferences, the same on all three | | |

`InMemorySecureStorage` takes the place of the real one in tests.

## In a web page

`SwiftMultiplatformKeyValue` is a second, small product: texts by name, kept in the browser's `localStorage`, with word of what other tabs change.
It builds everywhere, with `InMemoryKeyValueStore` for tests; `BrowserKeyValueStore` is there on WebAssembly. Build a web app with
`COMPOSE_PLATFORM=web`, which is what brings JavaScriptKit in. Storage that is full or switched off makes `set` say false.

## Add it to an app

```swift
.package(url: "https://github.com/CubanAzcuy/swift-multiplatform-storage.git", branch: "main")
```

The product is `SwiftMultiplatformStorage`. On Android its Kotlin half comes along by itself.


## Test

```sh
swift test -j 3
```

To work on several of these repos at once, put them side by side under their own names and set `SWIFT_MULTIPLATFORM_LOCAL` to that folder. Without it the
neighbours come from GitHub.

## License

[Apache License 2.0](LICENSE).

Parts are translated from the Android Open Source Project, under the Apache License 2.0. [NOTICE](NOTICE) says what comes from where; the license texts are in [LICENSES](LICENSES).

Want to help? See [Contributing](CONTRIBUTING.md).

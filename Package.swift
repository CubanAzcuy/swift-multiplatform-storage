// swift-tools-version:6.0
import PackageDescription

// The neighbours come from GitHub, or from the folder SWIFT_MULTIPLATFORM_LOCAL, where each has its repo's name.
func library(_ repo: String) -> Package.Dependency {
    Context.environment["SWIFT_MULTIPLATFORM_LOCAL"].map { .package(path: "\($0)/\(repo)") } ?? .package(url: "https://github.com/CubanAzcuy/\(repo).git", branch: "main")
}
let core: (String) -> Target.Dependency = { .product(name: $0, package: "swift-multiplatform") }
// Foundation brings 36 MB of data on Android and Linux; this has the few types that are needed.
let foundation = Target.Dependency.product(name: "SwiftMultiplatformFoundation", package: "swift-multiplatform", condition: .when(platforms: [.android, .linux]))

let package = Package(
    name: "swift-multiplatform-storage",
    platforms: [.iOS(.v17), .tvOS(.v17), .macOS(.v14)],
    products: [.library(name: "SwiftMultiplatformStorage", targets: ["SwiftMultiplatformStorage"])],
    dependencies: [library("swift-multiplatform")],
    targets: [
        // Folders, settings, secrets and encrypted files. Android uses the Keystore and Cipher (Kotlin, in Android/), Apple the Keychain and CryptoKit, Linux OpenSSL.
        .target(name: "SwiftMultiplatformStorage", dependencies: [core("SwiftMultiplatformRuntime"), foundation, .target(name: "CSwiftMultiplatformCrypto", condition: .when(platforms: [.linux]))]),
        .systemLibrary(name: "CSwiftMultiplatformCrypto", providers: [.apt(["libssl-dev"])]),
        .testTarget(name: "SwiftMultiplatformStorageTests", dependencies: ["SwiftMultiplatformStorage", core("SwiftMultiplatformRuntime")]),
    ],
    swiftLanguageModes: [.v5]
)

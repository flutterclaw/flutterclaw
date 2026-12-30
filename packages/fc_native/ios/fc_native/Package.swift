// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "fc_native",
  platforms: [
    .iOS("15.0")
  ],
  products: [
    .library(name: "fc-native", targets: ["fc_native"])
  ],
  dependencies: [
    .package(name: "FlutterFramework", path: "../FlutterFramework")
  ],
  targets: [
    .target(
      name: "fc_native",
      dependencies: [
        "FcEar",
        "FcVm",
        .product(name: "FlutterFramework", package: "FlutterFramework"),
      ],
      resources: [
        .process("PrivacyInfo.xcprivacy"),
        // As it is: the files have no extensions, and Xcode must not touch them.
        .copy("Machine"),
      ]
    ),
    // TinyASR, which turns speech into text. scripts/build-tinyasr.sh makes it.
    .binaryTarget(name: "TinyAsr", path: "TinyAsr.xcframework"),
    .target(name: "FcEar", dependencies: ["TinyAsr"]),
    // The machine for Linux, see tool/iphone_linux/README.md.
    .target(
      name: "FcVm",
      exclude: ["tinyemu/LICENSE"],
      cSettings: [
        // No mistake in the engine shall end the app.
        .define("NDEBUG"),
        // An interpreter that is compiled without optimization is of no use, not even for finding errors in the rest.
        .unsafeFlags(["-O3"]),
      ],
      linkerSettings: [
        .linkedLibrary("z"),
        .linkedLibrary("resolv"),
      ]
    ),
  ],
  cLanguageStandard: .gnu11
)

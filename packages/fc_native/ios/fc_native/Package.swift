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
        "CLiteRTLM",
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
    // LiteRT-LM of Google, which runs open language models on the graphics chip. Its part for Swift
    // would bring the whole repository with it, so we use the one for C.
    .binaryTarget(
      name: "CLiteRTLM",
      url:
        "https://github.com/google-ai-edge/LiteRT-LM/releases/download/v0.21.0/CLiteRTLM.xcframework.zip",
      checksum: "1bc82b9f478bd4dff4435adf8c23ebf499aa1891c44240a79476b916c7fa5ec5"
    ),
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

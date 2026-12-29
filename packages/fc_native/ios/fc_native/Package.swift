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
        .product(name: "FlutterFramework", package: "FlutterFramework")
      ],
      resources: [
        .process("PrivacyInfo.xcprivacy"),
        // As it is: the files have no extensions, and Xcode must not touch them.
        .copy("Machine"),
      ]
    )
  ]
)

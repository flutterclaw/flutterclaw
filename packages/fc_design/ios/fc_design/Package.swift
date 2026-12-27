// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "fc_design",
  platforms: [
    .iOS("15.0")
  ],
  products: [
    .library(name: "fc-design", targets: ["fc_design"])
  ],
  dependencies: [
    .package(name: "FlutterFramework", path: "../FlutterFramework")
  ],
  targets: [
    .target(
      name: "fc_design",
      dependencies: [
        .product(name: "FlutterFramework", package: "FlutterFramework")
      ],
      resources: [
        .process("PrivacyInfo.xcprivacy")
      ]
    )
  ]
)

// swift-tools-version: 6.1

import PackageDescription

// AMap's iOS SDK as a Swift Package.
//
// The four binary targets are AMap's static frameworks repacked as XCFrameworks by
// make-xcframeworks.sh; the 3DMap one has already been through patch.sh to demote its
// nanopb symbols. They are distributed as release assets.
//
// Tags follow the MAMapKit version. The 1.x.y numbering belonged to the CocoaPods era and
// is no longer maintained.
//
// AMapSDKLinkage is an empty placeholder target whose only job is to carry linkerSettings:
// a binaryTarget cannot declare the system libraries and frameworks it depends on, and
// those declarations used to live in the podspecs' spec.frameworks / spec.libraries.
//
// ⚠️ The host app still has to set `-ObjC` itself. SPM forbids unsafeFlags in a package
// consumed as a dependency, so it cannot be declared here. Without it AMap's ObjC
// categories are never loaded, which shows up as a runtime failure rather than a link
// error. See the README for the second requirement, copying AMap.bundle to the app root.
//
// ---
//
// 高德 iOS SDK 的 Swift Package 封装。
//
// 四个 binaryTarget 是高德的静态 framework 由 make-xcframeworks.sh 打成的 XCFramework，
// 其中 3DMap 已经过 patch.sh 降级 nanopb 符号。以 release asset 分发。
//
// tag 取 MAMapKit 的版本号。1.x.y 是 CocoaPods 时代的编号，已停止维护。
//
// AMapSDKLinkage 是一个空的占位 target，唯一作用是携带 linkerSettings —— binaryTarget
// 无法声明所依赖的系统库和系统 framework，而这些声明原本写在 podspec 的
// spec.frameworks / spec.libraries 里。
//
// ⚠️ 宿主 App 仍需自行设置 `-ObjC`。SPM 禁止被依赖的包使用 unsafeFlags，无法代为声明。
// 缺少它时高德的 ObjC category 不会被加载，表现为运行时崩溃而非链接报错。
// 另一件必做的事（把 AMap.bundle 拷到 App 根目录）见 README。

let package = Package(
    name: "AMapSDK",
    platforms: [
        .iOS(.v16),
    ],
    products: [
        .library(
            name: "AMapSDK",
            targets: [
                "AMapSDKLinkage",
                "MAMapKit",
                "AMapFoundationKit",
                "AMapLocationKit",
                "AMapSearchKit",
            ]
        ),
    ],
    targets: [
        .binaryTarget(
            name: "MAMapKit",
            url: "https://github.com/suunto-git/Amap-SDK/releases/download/11.3.300-spm/MAMapKit.xcframework.zip",
            checksum: "aebbb51280079b3ce26662bfc503cb06f3480338958cc66de1ac6c54756df4d2"
        ),
        .binaryTarget(
            name: "AMapFoundationKit",
            url: "https://github.com/suunto-git/Amap-SDK/releases/download/11.3.300-spm/AMapFoundationKit.xcframework.zip",
            checksum: "9d71e011762fbed624764a85a6ce0915c502343b63b859acae787f97ea6a7744"
        ),
        .binaryTarget(
            name: "AMapLocationKit",
            url: "https://github.com/suunto-git/Amap-SDK/releases/download/11.3.300-spm/AMapLocationKit.xcframework.zip",
            checksum: "13b90e4cc3a9354867d157d87ff03cdd27957c6c799a8b88b84b3c5e1bfc22d6"
        ),
        .binaryTarget(
            name: "AMapSearchKit",
            url: "https://github.com/suunto-git/Amap-SDK/releases/download/11.3.300-spm/AMapSearchKit.xcframework.zip",
            checksum: "fe819fece1249b6e5a5b75b12ff41fcb610b1edacd6035f13c866b20a8f2c718"
        ),

        .target(
            name: "AMapSDKLinkage",
            path: "Sources/AMapSDK",
            linkerSettings: [
                // The union of spec.libraries / spec.frameworks across the four podspecs.
                // 以下为四个 podspec 的 spec.libraries / spec.frameworks 并集。
                .linkedLibrary("z"),
                .linkedLibrary("c++"),

                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreLocation"),
                .linkedFramework("CoreTelephony"),
                .linkedFramework("CoreText"),
                .linkedFramework("ExternalAccessory"),
                .linkedFramework("GLKit"),
                .linkedFramework("OpenGLES"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("Security"),
                .linkedFramework("SystemConfiguration"),
            ]
        ),
    ]
)

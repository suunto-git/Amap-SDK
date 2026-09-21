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
            url: "https://github.com/suunto-git/Amap-SDK/releases/download/11.2.100/MAMapKit.xcframework.zip",
            checksum: "7ecc64114bb6040cd71ccedc0f3355761e3dbe2913675087bbbf9af3a99c1b3c"
        ),
        .binaryTarget(
            name: "AMapFoundationKit",
            url: "https://github.com/suunto-git/Amap-SDK/releases/download/11.2.100/AMapFoundationKit.xcframework.zip",
            checksum: "f594321878202247981f63d1d150757e2da3d435e5f369e88bf9cb5a0b768e0e"
        ),
        .binaryTarget(
            name: "AMapLocationKit",
            url: "https://github.com/suunto-git/Amap-SDK/releases/download/11.2.100/AMapLocationKit.xcframework.zip",
            checksum: "e74a20948c2f348b9b66d3d194deff73a21b72d17a79c69fcd65866506dc5f9f"
        ),
        .binaryTarget(
            name: "AMapSearchKit",
            url: "https://github.com/suunto-git/Amap-SDK/releases/download/11.2.100/AMapSearchKit.xcframework.zip",
            checksum: "0f38d6df9e2fa131f9c47568bef267598394fbc364d64ff5eb9ef70ab0a84ab6"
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

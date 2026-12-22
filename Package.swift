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
            url: "https://github.com/suunto-git/Amap-SDK/releases/download/11.3.300/MAMapKit.xcframework.zip",
            checksum: "0a916e90b6f8c5df8830d404214abd9f0236cbfea7a69b87d4baa9ce3f334d6f"
        ),
        .binaryTarget(
            name: "AMapFoundationKit",
            url: "https://github.com/suunto-git/Amap-SDK/releases/download/11.3.300/AMapFoundationKit.xcframework.zip",
            checksum: "d31e95aaa5ca1b0952242915c7e1094f68b519c6c11da7ae1dedf98920982d83"
        ),
        .binaryTarget(
            name: "AMapLocationKit",
            url: "https://github.com/suunto-git/Amap-SDK/releases/download/11.3.300/AMapLocationKit.xcframework.zip",
            checksum: "1bc4aafa5d66d0f547b27ce9dbb0e326e9d81136503aa73e61832ca60d0b1be4"
        ),
        .binaryTarget(
            name: "AMapSearchKit",
            url: "https://github.com/suunto-git/Amap-SDK/releases/download/11.3.300/AMapSearchKit.xcframework.zip",
            checksum: "c34bb751582632f1a10771e667e8f0e27ab1abc54b5671c080f5947c485e6c24"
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

# Amap-SDK

[English](README.md)

把高德 iOS SDK 封装成 Swift Package。二进制以 release asset 分发，
`Package.swift` 通过 `binaryTarget(url:checksum:)` 引用。

> **本仓库 release 里的 3DMap 包不是高德官网原样转存。**
> 上传前经过 `patch.sh` 处理（见下）。升级时务必走同一流程，否则宿主 App 会链接失败。

> CocoaPods 支持已移除。历史 podspec 仍可通过旧 tag 取用
> （如 `https://raw.githubusercontent.com/suunto-git/Amap-SDK/1.3.1/AMap3DMapKit-ST.podspec`），
> 但不再维护，新版本只发 SPM。

## 包结构

`Package.swift` 里 4 个 binaryTarget，加一个空的 `AMapSDKLinkage` target。

后者唯一作用是携带 `linkerSettings` —— binaryTarget 无法声明所依赖的系统库和系统
framework（`z` / `c++` / `GLKit` / `OpenGLES` / `QuartzCore` 等），而这些原本写在 podspec
的 `spec.frameworks` / `spec.libraries` 里，迁到 SPM 后必须有地方承接。

`import` 用的是各模块名（`MAMapKit` / `AMapFoundationKit` / `AMapLocationKit` /
`AMapSearchKit`）。`AMapSDK` 只是**产品名，不是模块**，`import AMapSDK` 会报
`Unable to find module dependency`。

## ⚠️ 宿主 App 必须做两件事

**1. 显式设置 `-ObjC`**

MAMapKit 一个包就有 102 个 ObjC category（Foundation 和 Search 各 34 个）。静态库里的
category 不产生新的链接符号，链接器按需加载时看不到「有人用它」就整个丢掉，
**表现为运行时方法找不到或崩溃，没有任何链接期报错**。

SPM 禁止被依赖的包使用 `unsafeFlags`，无法代为声明，只能由宿主 App 在 target 级设置：

```
$(inherited)
-ObjC
```

`$(inherited)` 必须带上，否则会覆盖掉其他来源（如 CocoaPods xcconfig）的链接参数。

**2. 把 `AMap.bundle` 拷到 App 根目录**

MAMapKit 用 `[NSBundle mainBundle]` 拼出 `AMap.bundle` 的路径再 `bundleWithURL:`
（二进制里只有 `mainBundle` / `bundleWithURL:`，没有 `bundleWithIdentifier:` 或
`bundleForClass:`）。而 SPM 会把整个 framework 连同资源放进 `.app/Frameworks/`，
代码本身是静态链进主二进制的，于是 mainBundle 下找不到 → URL 为 nil →

```
*** Terminating app due to uncaught exception 'NSInvalidArgumentException',
    reason: '*** -[NSBundle initWithURL:]: nil URL argument'
```

需要在 App target 加一个 **Run Script** 阶段（放在 Embed Frameworks 之后，
取消勾选 Based on dependency analysis）：

```sh
# 把 AMap.bundle 从嵌入的 framework 里提到 App 根目录。
# MAMapKit 通过 mainBundle 定位该 bundle，留在 Frameworks/ 下它找不到。
SRC="${BUILT_PRODUCTS_DIR}/${FRAMEWORKS_FOLDER_PATH}/MAMapKit.framework/AMap.bundle"
DST="${BUILT_PRODUCTS_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"

if [ -d "$SRC" ]; then
    rm -rf "${DST}/AMap.bundle"
    cp -R "$SRC" "${DST}/"
else
    echo "warning: 未找到 $SRC，地图资源可能无法加载"
fi
```

从**已嵌入的 framework** 里读、而不是引用仓库内路径，是刻意的：包现在以
`binaryTarget(url:checksum:)` 分发，XCFramework 落在 DerivedData 里，没有稳定路径可引用。

只有 MAMapKit 需要这样处理。`AMapSearch.bundle` / `AMapLocation.bundle` 虽然也在各自
framework 内，但二进制里没有按名字查找它们的字符串。

---

## ⚠️ 上传 release asset 前必须运行 patch.sh

MAMapKit 11.x 是高德的新地图引擎，把 nanopb 静态链了进去，但只给包装层加了 `asl_`
前缀（`asl_pb_encode` / `asl_pb_decode`），nanopb 自身 `pb_encode.c` / `pb_decode.c` /
`pb_common.c` 里的三个核心函数没改名，裸着导出：

```
_pb_ostream_from_buffer   _pb_istream_from_buffer   _pb_release
```

这与 Firebase 依赖的 nanopb 重复定义。两边都是静态库且整块加载，链接宿主 App 时报：

```
ld: 3 duplicate symbols
```

同批的 `asl_md5_*` / `asl_crc32` 都加了前缀，说明高德本来就有隔离规范，**这是疏忽而非
设计**，后续版本可能修掉——届时 `patch.sh` 会自动跳过该步骤并在日志里说明。

受影响版本（已实测）：

| 3DMap 版本 | 裸 nanopb 符号 |
|---|---|
| 9.2.1 | 0 |
| 9.7.0（9.x 线最高） | 0 |
| 11.1.200 | 3 |
| 11.2.000 | 3 |
| 11.2.100 | 3 |
| 11.3.300 | 3 |

整条 11.x 线都受影响，最新版也没修。

### patch.sh 做什么

1. **降级 nanopb 符号**（必须）—— 用 `ld -r -unexported_symbols_list` 把上述三个符号
   降为 local。只对确实导出它们的 framework 生效，其余跳过。
2. **`strip -x`**（可选，**默认关**，`--strip` 开启）—— 去掉非全局符号。
   MAMapKit 磁盘 264M → 130M。不影响链接所需的导出符号，但它改动的是本来不需要动的
   二进制，所以默认不做。

   顺序有依赖：先 localize 再 strip。localize 把符号降为 local，strip 再把 local 符号
   彻底删除；反过来做则第一步无效。脚本内部已保证顺序。

### 只处理有冲突的包

**没有裸 nanopb 符号的包不要过 `patch.sh`。** 发布出去的包与高德原包差异越小越好——
差异范围越窄，出问题时越容易判断是不是我们改出来的。

目前只有 **3DMap** 需要处理，Foundation / Location / Search 直接进下一步。

---

## 发布流程

### 1. 下载并处理

从高德官网下载四个 SDK 的 zip。只把 3DMap 那个单独放一个目录跑 `patch.sh`：

```bash
mkdir ~/Downloads/amap-3dmap-only
cp ~/Downloads/AMap_iOS_3DMap_Lib_V11.2.100.zip ~/Downloads/amap-3dmap-only/
./patch.sh ~/Downloads/amap-3dmap-only ~/Downloads/amap-patched
```

### 2. 打成 XCFramework

把处理后的 3DMap 和另外三个原包放进同一个目录：

```bash
./make-xcframeworks.sh ~/Downloads/amap-all ~/Downloads/amap-xcframeworks
```

高德只发 `.framework`（不含 `arm64` 模拟器切片，自 `MAMapKit 11.3.300` 起仅提供真机 `arm64` 切片），而 binaryTarget 只接受
XCFramework，且 Xcode 在模拟器构建时也会校验 XCFramework 切片。因此脚本提取真机 `arm64` 切片，并为四个包统一配上极小的
`ios-arm64_x86_64-simulator` 空静态 stub（供宿主 App 在 `#if !targetEnvironment(simulator)` 下通过 Apple Silicon / Intel 模拟器编译），同时补上 `AMapSearchKit` 缺失的
`CFBundleIdentifier`（高德漏的，SPM 会把 framework 拷进 `.app/Frameworks/`，
Info.plist 必须合法）。

结束前自校验：slice 标记正确、裸 nanopb 符号为 0（漏跑 `patch.sh` 会在这里被拦下）、
架构未变；并打印每个 zip 的 SPM checksum。

### 3. 发布

1. 用上一步打印的 checksum 更新 `Package.swift` 里四个 binaryTarget 的 `url` 和
   `checksum`。**zip 输出不是确定性的（含时间戳），重新生成会得到不同 checksum，
   必须与实际上传的文件一一对应。**
2. 提交，打 tag（取 MAMapKit 版本号，如 `11.2.100`），推送。
3. 创建 release，上传四个 `.xcframework.zip`。release notes 注明本次 `patch.sh` 的处理项。

**不要替换已发布 tag 下的 asset。** SPM 会缓存已下载的 artifact，替换后缓存已预热的
机器仍用旧包；即便 checksum 对不上，症状也只是解析失败，看不出是 asset 被换过。
永远发新 tag。

---

## 版本记录

| tag | 3DMap | Foundation | Location | Search | 分发 | patch.sh |
|---|---|---|---|---|---|---|
| 1.2.0 | 9.2.1 | 1.8.2 | 2.8.0 | 9.7.4 | CocoaPods | 不需要（9.2.1 无冲突） |
| 1.3.0 | 11.2.000 | 1.9.0 (NO_IDFA) | 2.12.0 | 9.8.0 | CocoaPods | **未处理 —— 3DMap 包带 nanopb 冲突，宿主 App 链接失败，不可用** |
| 1.3.1 | 11.2.100 | 1.9.1 (NO_IDFA) | 2.12.2 | 9.8.1 | CocoaPods | 仅 3DMap 降级 3 个符号（未 strip） |
| 11.2.100 | 11.2.100 | 1.9.1 (NO_IDFA) | 2.12.2 | 9.8.1 | SPM | 同 1.3.1，另打成 XCFramework |
| **11.3.300** | 11.3.300 (arm64 + sim stub) | 1.9.5 (NO_IDFA) | 2.12.2 | 9.8.1 | **SPM** | 仅 3DMap 降级 3 个符号（未 strip）；4 个 XCFramework 均包含 `ios-arm64_x86_64-simulator` 空 stub 切片以支持模拟器构建 |
| **11.3.300-spm** | 11.3.300 | 1.9.5 (NO_IDFA) | 2.12.2 | 9.8.1 | **SPM** | 二进制与 11.3.300 相同；11.3.300 会被 App Store Connect 拒收，这一版给真机 Info.plist 补了 `CFBundleShortVersionString`，并把 `MinimumOSVersion` 改为 16.0 |

`1.x.y` 是 CocoaPods 时代的 fork 版本号，已停止维护。SPM 的 tag 取 MAMapKit 版本号。

11.3.300 这组版本宏互相满足：

| 组件 | 版本宏 | 要求 Foundation ≥ |
|---|---|---|
| MAMapKit 11.3.300 | 11030300 | 10900 |
| AMapLocationKit 2.12.2 | 201202 | 10900 |
| AMapSearchKit 9.8.1 | 90801 | 10900 |
| AMapFoundationKit 1.9.5 | **10905** | — |

已交叉验证：三个 SDK 对 AMapFoundation 的符号依赖（分别 26 / 28 / 14 个）在 1.9.5 中
无一缺失。

#!/bin/bash
#
# make-xcframeworks.sh — repack AMap's fat .frameworks as XCFrameworks for SPM.
#
# AMap only ships fat .framework bundles (x86_64 and arm64 in one Mach-O static archive)
# while SPM's binaryTarget accepts XCFrameworks only, so they have to be split and
# repacked here.
#
# Flow: extract the device (arm64) slice from each framework and pair it with a tiny empty
# ios-arm64_x86_64-simulator stub slice → combine with xcodebuild -create-xcframework →
# zip → compute the SPM checksum.
#
# Why a simulator stub: AMap ships no arm64 simulator slices (and MAMapKit 11.3.300+ drops
# x86_64 too), while Xcode evaluates binaryTarget XCFrameworks on iOS Simulator builds too
# (PBXBuildFile platformFilters cannot exclude iphonesimulator separately from iphoneos).
# Host apps guard AMap imports with `#if !targetEnvironment(simulator)`, so a minimal empty
# static stub for arm64 + x86_64 simulator satisfies ProcessXCFramework and linking without
# touching the real ios-arm64 device binary.
#
# ⚠️ The 3DMap input must already have been through patch.sh (see README). This script
#    does no symbol work of its own, but it does verify that no bare nanopb symbols remain
#    — skipping patch.sh is caught here.
#
# Usage:
#   ./make-xcframeworks.sh <dir of framework zips> [output dir (default ./dist-spm)]
#
# ---
#
# make-xcframeworks.sh — 把高德的 fat .framework 打成 SPM 用的 XCFramework。
#
# 高德只发 fat .framework（x86_64 + arm64 在同一个 Mach-O 静态归档里），而 SPM 的
# binaryTarget 只接受 XCFramework，所以必须自己拆分重打。
#
# 流程：每个 framework 提取真机(arm64)切片，并配一个极小的 ios-arm64_x86_64-simulator 空 stub
# 切片 → xcodebuild -create-xcframework 合成 → 打 zip → 算 SPM checksum。
#
# 为什么用模拟器空 stub：高德不提供 arm64 模拟器切片（MAMapKit 11.3.300+ 连 x86_64 也移除），
# 而 Xcode 在模拟器构建时同样会校验 binaryTarget XCFramework（platformFilters 无法在 ios 内单独
# 排除 iphonesimulator）。宿主 App 用 `#if !targetEnvironment(simulator)` 隔离高德代码，因此
# 给模拟器提供空静态 stub 即可让 Apple Silicon / Intel 模拟器顺利编过，同时保持真机 arm64 原样。
#
# ⚠️ 输入必须是已经过 patch.sh 处理的 3DMap 包（见 README）。本脚本不做符号处理，
#    但会在最后校验裸 nanopb 符号为 0，漏跑 patch.sh 会在这里被拦下。
#
# 用法:
#   ./make-xcframeworks.sh <framework zip 所在目录> [输出目录(默认 ./dist-spm)]
#
set -euo pipefail

SRC_DIR="${1:?用法: ./make-xcframeworks.sh <framework zip 所在目录> [输出目录]}"
OUT_DIR="${2:-./dist-spm}"

DEVICE_ARCH=arm64
SIM_ARCHS=(arm64 x86_64)
SIM_MIN_IOS=16.0
DEVICE_MIN_IOS=16.0
NANOPB_RE='_pb_(ostream|istream)_from_buffer|_pb_release'
SIM_SDK="$(xcrun --sdk iphonesimulator --show-sdk-path)"

SRC_DIR="$(cd "$SRC_DIR" && pwd)"
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "源:   $SRC_DIR"
echo "输出: $OUT_DIR"
echo ""

# 缺 CFBundleIdentifier 时补上，沿用高德其余三个包的 com.autonavi.<Name> 命名。
ensure_bundle_identifier() {
    local fw_dir="$1" name="$2"
    local plist="$fw_dir/Info.plist"
    [[ -f "$plist" ]] || { echo "  $name 缺少 Info.plist"; exit 1; }

    if /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$plist" > /dev/null 2>&1; then
        return
    fi
    /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string com.autonavi.$name" "$plist"
    echo "  $name: 补写 CFBundleIdentifier = com.autonavi.$name"
}

# App Store 会校验 .app/Frameworks/ 下每个 framework 的这两个字段（ITMS-90057、ITMS-90530、ITMS-90362）。
set_app_store_plist_keys() {
    local plist="$1/Info.plist"

    set_plist_string "$plist" CFBundleShortVersionString 1.0
    set_plist_string "$plist" MinimumOSVersion "$DEVICE_MIN_IOS"
}

set_plist_string() {
    local plist="$1" key="$2" value="$3"

    /usr/libexec/PlistBuddy -c "Set :$key $value" "$plist" 2> /dev/null \
        || /usr/libexec/PlistBuddy -c "Add :$key string $value" "$plist"
}

# 生成仅供 iOS 模拟器（arm64 + x86_64）通过 XCFramework 校验与链接的空静态 stub framework。
make_simulator_stub_framework() {
    local dst_dir="$1" name="$2" bundle_id="$3"
    local dst_fw="$dst_dir/$name.framework"
    mkdir -p "$dst_fw/Headers" "$dst_fw/Modules"

    cat > "$dst_fw/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>$name</string>
	<key>CFBundleIdentifier</key>
	<string>$bundle_id</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>$name</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0</string>
	<key>CFBundleSupportedPlatforms</key>
	<array>
		<string>iPhoneSimulator</string>
	</array>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>MinimumOSVersion</key>
	<string>$SIM_MIN_IOS</string>
</dict>
</plist>
EOF

    cat > "$dst_fw/Headers/$name.h" <<EOF
// Empty iOS Simulator stub for $name.
EOF
    cat > "$dst_fw/Modules/module.modulemap" <<EOF
framework module $name {
  umbrella header "$name.h"
  export *
}
EOF

    local stub_c="$dst_dir/${name}_stub.c"
    printf 'static const int _amap_%s_simulator_stub = 0;\n' "$name" > "$stub_c"

    local lib_args=() arch
    for arch in "${SIM_ARCHS[@]}"; do
        xcrun --sdk iphonesimulator clang -c -arch "$arch" \
            -isysroot "$SIM_SDK" \
            -mios-simulator-version-min="$SIM_MIN_IOS" \
            -o "$dst_dir/${name}_${arch}.o" "$stub_c"
        ar crs "$dst_dir/${name}_${arch}.a" "$dst_dir/${name}_${arch}.o"
        lib_args+=("-arch" "$arch" "$dst_dir/${name}_${arch}.a")
    done
    lipo -create "${lib_args[@]}" -output "$dst_fw/$name"
}

shopt -s nullglob
zips=("$SRC_DIR"/*.zip)
raw_fws=("$SRC_DIR"/*.framework)
shopt -u nullglob
[[ ${#zips[@]} -gt 0 || ${#raw_fws[@]} -gt 0 ]] || { echo "$SRC_DIR 下没有 .zip 或 .framework"; exit 1; }

REPORT="$WORK/report.txt"
: > "$REPORT"

process_framework() {
    local fw_dir="$1"
    local name binary archs arch_list dev sim bundle_id xcf expected_ids checksum size plist ids nanopb slice_dir b n

    name="$(basename "$fw_dir" .framework)"
    binary="$fw_dir/$name"
    [[ -f "$binary" ]] || return 0

    echo "== $name"

    archs="$(lipo -archs "$binary")"
    read -r -a arch_list <<< "$archs"
    grep -qw "$DEVICE_ARCH" <<< "$archs" || { echo "  缺少 $DEVICE_ARCH 切片（实有: $archs）"; exit 1; }

    dev="$WORK/split/$name/device"
    sim="$WORK/split/$name/simulator"
    mkdir -p "$dev" "$sim"
    cp -R "$fw_dir" "$dev/"
    find "$dev/$name.framework" -name '.DS_Store' -delete
    if [[ ${#arch_list[@]} -gt 1 ]]; then
        lipo -thin "$DEVICE_ARCH" "$binary" -output "$dev/$name.framework/$name"
    fi

    # 即便是静态 framework，SPM 也会把整个 .framework 拷进 .app/Frameworks/
    # 承载资源，因此 Info.plist 必须合法。高德的 AMapSearchKit 漏了
    # CFBundleIdentifier，会导致构建报
    # "did not have a CFBundleIdentifier in its Info.plist"。
    ensure_bundle_identifier "$dev/$name.framework" "$name"
    set_app_store_plist_keys "$dev/$name.framework"
    bundle_id="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$dev/$name.framework/Info.plist")"
    make_simulator_stub_framework "$sim" "$name" "$bundle_id"

    expected_ids="ios-$DEVICE_ARCH,ios-arm64_x86_64-simulator"
    xcf="$OUT_DIR/$name.xcframework"
    rm -rf "$xcf"
    xcodebuild -create-xcframework \
        -framework "$dev/$name.framework" \
        -framework "$sim/$name.framework" \
        -output "$xcf" > /dev/null

    rm -f "$OUT_DIR/$name.xcframework.zip"
    ( cd "$OUT_DIR" && zip -qyr9 "$name.xcframework.zip" "$name.xcframework" )

    checksum="$(swift package compute-checksum "$OUT_DIR/$name.xcframework.zip")"
    size="$(du -h "$OUT_DIR/$name.xcframework.zip" | cut -f1 | tr -d ' ')"

    # 校验：slice 都在、平台标记正确、裸 nanopb 符号为 0。
    plist="$xcf/Info.plist"
    ids="$(plutil -extract AvailableLibraries json -o - "$plist" \
           | python3 -c 'import sys,json;print(",".join(sorted(l["LibraryIdentifier"] for l in json.load(sys.stdin))))')"
    nanopb=0
    for slice_dir in "$xcf"/*/; do
        b="$slice_dir/$name.framework/$name"
        [[ -f "$b" ]] || continue
        n="$(nm -gU "$b" 2>/dev/null | grep -cE "$NANOPB_RE" || true)"
        nanopb=$((nanopb + n))
    done

    echo "$name|$ids|$expected_ids|$nanopb|$checksum|$size" >> "$REPORT"
    echo "  -> $name.xcframework.zip ($size)"
}

if [[ ${#zips[@]} -gt 0 ]]; then
    for zip_path in "${zips[@]}"; do
        stage="$WORK/$(basename "${zip_path%.zip}")"
        mkdir -p "$stage"
        unzip -q "$zip_path" -d "$stage"

        while IFS= read -r fw_dir; do
            process_framework "$fw_dir"
        done < <(find "$stage" -name '*.framework' -type d)
    done
fi

if [[ ${#raw_fws[@]} -gt 0 ]]; then
    for fw_dir in "${raw_fws[@]}"; do
        process_framework "$fw_dir"
    done
fi

echo ""
echo "=== 校验 ==="
fail=0
while IFS='|' read -r name ids expected_ids nanopb checksum size; do
    if [[ "$ids" != "$expected_ids" ]]; then
        echo "❌ $name slice 标记异常: 期望 $expected_ids，实为 $ids"; fail=1
    elif [[ "$nanopb" -ne 0 ]]; then
        echo "❌ $name 仍有 $nanopb 个裸 nanopb 符号（是否漏跑 patch.sh？）"; fail=1
    else
        echo "✅ $name  $ids"
    fi
done < "$REPORT"

[[ $fail -eq 0 ]] || { echo ""; echo "存在未通过校验的 XCFramework。"; exit 1; }

echo ""
echo "=== Package.swift 用的 checksum ==="
while IFS='|' read -r name ids expected_ids nanopb checksum size; do
    printf '%-20s %s  (%s)\n' "$name" "$checksum" "$size"
done < "$REPORT"

#!/bin/bash
#
# make-xcframeworks.sh — repack AMap's fat .frameworks as XCFrameworks for SPM.
#
# AMap only ships fat .framework bundles (x86_64 and arm64 in one Mach-O static archive)
# while SPM's binaryTarget accepts XCFrameworks only, so they have to be split and
# repacked here.
#
# Flow: split each framework by arch into device (arm64) and simulator (x86_64) →
# combine with xcodebuild -create-xcframework → zip → compute the SPM checksum.
#
# On platform detection: AMap's binaries carry the old LC_VERSION_MIN_IPHONEOS load
# command and the x86_64 slice is not explicitly marked as a simulator platform. In
# practice xcodebuild infers it correctly from the architecture (x86_64 → ios + simulator
# variant), so rewriting the load command with vtool is not needed. The script verifies
# this afterwards.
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
# 流程：每个 framework 按 arch 拆成真机(arm64) / 模拟器(x86_64) 两份 →
# xcodebuild -create-xcframework 合成 → 打 zip → 算 SPM checksum。
#
# 关于平台识别：高德的二进制用的是老式 LC_VERSION_MIN_IPHONEOS，x86_64 切片并未显式
# 标记为 simulator 平台。实测 xcodebuild 能从架构正确推断（x86_64 → ios + simulator
# variant），不需要用 vtool 改写 load command。生成后脚本会校验这一点。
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
SIM_ARCH=x86_64
NANOPB_RE='_pb_(ostream|istream)_from_buffer|_pb_release'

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

shopt -s nullglob
zips=("$SRC_DIR"/*.zip)
shopt -u nullglob
[[ ${#zips[@]} -gt 0 ]] || { echo "$SRC_DIR 下没有 .zip"; exit 1; }

REPORT="$WORK/report.txt"
: > "$REPORT"

for zip_path in "${zips[@]}"; do
    stage="$WORK/$(basename "${zip_path%.zip}")"
    mkdir -p "$stage"
    unzip -q "$zip_path" -d "$stage"

    while IFS= read -r fw_dir; do
        name="$(basename "$fw_dir" .framework)"
        binary="$fw_dir/$name"
        [[ -f "$binary" ]] || continue

        echo "== $name"

        archs="$(lipo -archs "$binary")"
        for needed in "$DEVICE_ARCH" "$SIM_ARCH"; do
            grep -qw "$needed" <<< "$archs" || { echo "  缺少 $needed 切片（实有: $archs）"; exit 1; }
        done

        dev="$WORK/split/$name/device"
        sim="$WORK/split/$name/simulator"
        mkdir -p "$dev" "$sim"
        cp -R "$fw_dir" "$dev/"
        cp -R "$fw_dir" "$sim/"
        lipo -thin "$DEVICE_ARCH" "$binary" -output "$dev/$name.framework/$name"
        lipo -thin "$SIM_ARCH"    "$binary" -output "$sim/$name.framework/$name"

        # 即便是静态 framework，SPM 也会把整个 .framework 拷进 .app/Frameworks/
        # 承载资源，因此 Info.plist 必须合法。高德的 AMapSearchKit 漏了
        # CFBundleIdentifier，会导致构建报
        # "did not have a CFBundleIdentifier in its Info.plist"。
        ensure_bundle_identifier "$dev/$name.framework" "$name"
        ensure_bundle_identifier "$sim/$name.framework" "$name"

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

        # 校验：两个 slice 都在、平台标记正确、裸 nanopb 符号为 0。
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

        echo "$name|$ids|$nanopb|$checksum|$size" >> "$REPORT"
        echo "  -> $name.xcframework.zip ($size)"
    done < <(find "$stage" -name '*.framework' -type d)
done

echo ""
echo "=== 校验 ==="
fail=0
while IFS='|' read -r name ids nanopb checksum size; do
    if [[ "$ids" != "ios-$DEVICE_ARCH,ios-$SIM_ARCH-simulator" ]]; then
        echo "❌ $name slice 标记异常: $ids"; fail=1
    elif [[ "$nanopb" -ne 0 ]]; then
        echo "❌ $name 仍有 $nanopb 个裸 nanopb 符号（是否漏跑 patch.sh？）"; fail=1
    else
        echo "✅ $name  $ids"
    fi
done < "$REPORT"

[[ $fail -eq 0 ]] || { echo ""; echo "存在未通过校验的 XCFramework。"; exit 1; }

echo ""
echo "=== Package.swift 用的 checksum ==="
while IFS='|' read -r name ids nanopb checksum size; do
    printf '%-20s %s  (%s)\n' "$name" "$checksum" "$size"
done < "$REPORT"

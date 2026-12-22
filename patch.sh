#!/bin/bash
#
# patch.sh — prepare AMap's official SDK zips before uploading them as release assets.
#
# Two things:
#
#   1) Demote the nanopb symbols (required, or the host app fails to link)
#      MAMapKit 11.x is AMap's new map engine and links nanopb in statically. Only the
#      wrapper layer got a prefix (asl_pb_encode / asl_pb_decode); the three core
#      functions in nanopb's own pb_encode.c / pb_decode.c / pb_common.c keep their
#      original names and are exported as-is:
#
#          _pb_ostream_from_buffer   _pb_istream_from_buffer   _pb_release
#
#      These collide with the nanopb Firebase links. Both are static libraries and load
#      as a whole, so linking the host app fails with `ld: 3 duplicate symbols`. This
#      script uses ld -r to turn them into local symbols. asl_md5_* and asl_crc32 from
#      the same batch are prefixed, so AMap clearly has an isolation convention — this is
#      an oversight rather than a design choice, and a later release may fix it, at which
#      point this step is skipped automatically.
#
#   2) strip -x (optional, off by default)
#      Drops non-global symbols. MAMapKit goes from 264M to 130M on disk. It does not
#      affect the exported symbols linking needs, but it modifies a binary that otherwise
#      would not need touching, so it is off by default — the smaller the difference
#      between what we publish and what AMap publishes, the better.
#
#      Order matters: localize first, strip second. Localizing turns the symbols local and
#      stripping then removes them entirely; the reverse order makes the first step a
#      no-op. The script enforces this.
#
# Only run this over packages that actually conflict. A zip with no bare nanopb symbols
# and no --strip comes out unchanged in content but still repacked — **upload AMap's
# original for those instead of putting them through this script**.
#
# Usage:
#   ./patch.sh <dir of official zips> [output dir (default ./dist)] [--strip]
#   ./patch.sh ~/Downloads/amap-3dmap-only
#
# Output zips keep the input filenames and can be uploaded as release assets directly.
#
# ---
#
# patch.sh — 发布 release asset 之前，处理高德官方下载的 SDK zip。
#
# 做两件事：
#
#   1) 降级 nanopb 符号（必须，否则宿主 App 链接失败）
#      MAMapKit 11.x 是高德的新地图引擎，把 nanopb 静态链了进去，但只给包装层加了
#      asl_ 前缀（asl_pb_encode / asl_pb_decode），nanopb 自身 pb_encode.c /
#      pb_decode.c / pb_common.c 里的三个核心函数没改名，裸着导出：
#
#          _pb_ostream_from_buffer   _pb_istream_from_buffer   _pb_release
#
#      这与 Firebase 依赖的 nanopb 重复定义，两边都是静态库且整块加载，链接宿主 App
#      时报 `ld: 3 duplicate symbols`。本脚本用 ld -r 把这三个符号降为 local。
#      同批的 asl_md5_* / asl_crc32 都加了前缀，说明高德本来就有隔离规范，这是疏忽
#      而非设计，后续版本可能修掉——届时本步骤会自动跳过。
#
#   2) strip -x（可选，默认关）
#      去掉非全局符号。MAMapKit 磁盘 264M → 130M。不影响链接所需的导出符号，
#      但它改动的是本来不需要动的二进制，默认不做——发布出去的包与高德原包
#      差异越小越好。
#
#      顺序有依赖：必须先 localize 再 strip。localize 把符号降为 local，
#      strip 再把 local 符号彻底删除；反过来做则第一步无效。脚本内部已保证顺序。
#
# 只需要处理有冲突的包。没有裸 nanopb 符号又不 strip 的 zip，本脚本不会改动其内容，
# 但仍会重新打包——**这类包应当直接上传高德原包，不要经过本脚本**。
#
# 用法:
#   ./patch.sh <官方 zip 所在目录> [输出目录(默认 ./dist)] [--strip]
#   ./patch.sh ~/Downloads/amap-3dmap-only
#
# 输出的 zip 保持与输入同名，可直接上传为 release asset。
#
set -euo pipefail

SRC_DIR="${1:?用法: ./patch.sh <官方 zip 所在目录> [输出目录] [--strip]}"
OUT_DIR="${2:-./dist}"
DO_STRIP=0
for arg in "$@"; do
    [[ "$arg" == "--strip" ]] && DO_STRIP=1
done

# 与 Firebase 的 nanopb 冲突的三个符号。
NANOPB_SYMS=(_pb_ostream_from_buffer _pb_istream_from_buffer _pb_release)
NANOPB_RE='_pb_(ostream|istream)_from_buffer|_pb_release'

SRC_DIR="$(cd "$SRC_DIR" && pwd)"
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

printf '%s\n' "${NANOPB_SYMS[@]}" > "$WORK/unexported.txt"

echo "源:     $SRC_DIR"
echo "输出:   $OUT_DIR"
echo "strip:  $([[ $DO_STRIP -eq 1 ]] && echo 开 || echo 关)"
echo ""

# 把 framework 二进制里指定的符号降为 local。
# 二进制可能是 fat 静态归档（每个 slice 是 ar archive）或单架构静态归档（如 11.3.300+
# 的 arm64-only MAMapKit）。逐 arch 拆开、对定义了目标符号的成员做 ld -r，再重建归档并合回。
localize_symbols() {
    local binary="$1"
    local dir slices=() archs=() arch members=() m

    read -r -a archs <<< "$(lipo -archs "$binary")"
    for arch in "${archs[@]}"; do
        dir="$WORK/localize/$arch"
        rm -rf "$dir"; mkdir -p "$dir"
        if [[ ${#archs[@]} -eq 1 ]]; then
            cp "$binary" "$dir/slice.a"
        else
            lipo -thin "$arch" "$binary" -output "$dir/slice.a"
        fi
        ( cd "$dir" && ar x slice.a )

        # ar t 会列出 __.SYMDEF 索引项，重建归档时不能当成员传进去。
        members=()
        while IFS= read -r m; do
            [[ "$m" == __.SYMDEF* ]] && continue
            members+=("$m")
        done < <(ar t "$dir/slice.a")

        for m in "${members[@]}"; do
            if nm -gU "$dir/$m" 2>/dev/null | grep -qE "$NANOPB_RE"; then
                echo "      [$arch] $m"
                ld -r -arch "$arch" -unexported_symbols_list "$WORK/unexported.txt" \
                   -o "$dir/patched.o" "$dir/$m"
                mv "$dir/patched.o" "$dir/$m"
            fi
        done

        ( cd "$dir" && ar crs out.a "${members[@]}" )
        slices+=("-arch" "$arch" "$dir/out.a")
    done

    if [[ ${#archs[@]} -eq 1 ]]; then
        cp "$WORK/localize/${archs[0]}/out.a" "$binary"
    else
        lipo -create "${slices[@]}" -output "$binary"
    fi
}

shopt -s nullglob
zips=("$SRC_DIR"/*.zip)
shopt -u nullglob
[[ ${#zips[@]} -gt 0 ]] || { echo "$SRC_DIR 下没有 .zip"; exit 1; }

REPORT="$WORK/report.txt"
: > "$REPORT"

for zip_path in "${zips[@]}"; do
    zip_name="$(basename "$zip_path")"
    echo "== $zip_name"

    stage="$WORK/stage/${zip_name%.zip}"
    rm -rf "$stage"; mkdir -p "$stage"
    unzip -q "$zip_path" -d "$stage"

    found=0
    while IFS= read -r fw_dir; do
        fw_name="$(basename "$fw_dir" .framework)"
        binary="$fw_dir/$fw_name"
        [[ -f "$binary" ]] || continue
        found=1

        before_globals="$(nm -gU "$binary" 2>/dev/null | grep -c . || true)"
        before_archs="$(lipo -archs "$binary" | tr ' ' ',')"
        before_nanopb="$(nm -gU "$binary" 2>/dev/null | grep -cE "$NANOPB_RE" || true)"

        if [[ "$before_nanopb" -gt 0 ]]; then
            echo "  $fw_name: 降级 $before_nanopb 个裸 nanopb 符号 ..."
            localize_symbols "$binary"
        else
            echo "  $fw_name: 无裸 nanopb 符号，跳过降级"
        fi

        if [[ $DO_STRIP -eq 1 ]]; then
            strip -x "$binary"
        fi

        after_globals="$(nm -gU "$binary" 2>/dev/null | grep -c . || true)"
        after_archs="$(lipo -archs "$binary" | tr ' ' ',')"
        after_nanopb="$(nm -gU "$binary" 2>/dev/null | grep -cE "$NANOPB_RE" || true)"
        expected_globals=$((before_globals - before_nanopb))

        echo "$fw_name|$before_nanopb|$after_nanopb|$before_globals|$after_globals|$expected_globals|$before_archs|$after_archs" >> "$REPORT"
    done < <(find "$stage" -name '*.framework' -type d)

    [[ $found -eq 1 ]] || { echo "  $zip_name 里没找到 framework"; exit 1; }

    rm -f "$OUT_DIR/$zip_name"
    find "$stage" -name '.DS_Store' -delete
    ( cd "$stage" && zip -qyr9 "$OUT_DIR/$zip_name" . )
    echo "  -> $OUT_DIR/$zip_name ($(du -h "$OUT_DIR/$zip_name" | cut -f1))"
done

echo ""
echo "=== 校验 ==="
fail=0
while IFS='|' read -r name before_np after_np before_g after_g expected_g before_a after_a; do
    if [[ "$after_np" -ne 0 ]]; then
        echo "❌ $name 仍有 $after_np 个裸 nanopb 符号"; fail=1
    elif [[ "$after_g" -ne "$expected_g" ]]; then
        # 降级会让导出符号正好少 before_np 个；strip 只删非全局符号，不应再变。
        echo "❌ $name 导出符号数异常: 期望 $expected_g，实为 $after_g"; fail=1
    elif [[ "$before_a" != "$after_a" ]]; then
        echo "❌ $name 架构切片变化: $before_a -> $after_a"; fail=1
    else
        echo "✅ $name  导出符号 $before_g -> $after_g  架构 $after_a"
    fi
done < "$REPORT"

if [[ $fail -ne 0 ]]; then
    echo ""
    echo "存在未通过校验的 framework。"
    exit 1
fi

# 本次是否有任何 framework 真的带裸 nanopb 符号。全为 0 说明高德已经修掉了导出问题，
# 这一步不再需要 —— 值得显式提示，否则这个脚本会被无限期地照着流程跑下去。
total_nanopb=0
while IFS='|' read -r _ before_np _ _ _ _ _ _; do
    total_nanopb=$((total_nanopb + before_np))
done < "$REPORT"

echo ""
if [[ "$total_nanopb" -eq 0 ]]; then
    echo "════════════════════════════════════════════════════════════════"
    echo "  输入的包里没有裸 nanopb 符号。"
    echo ""
    echo "  说明高德已经修掉了符号导出问题，patch.sh 不再需要执行。"
    echo "  No bare nanopb symbols found — AMap has fixed the symbol"
    echo "  export, patch.sh is no longer needed."
    echo ""
    if [[ $DO_STRIP -eq 1 ]]; then
        echo "  本次仅执行了 strip -x。如果不需要 strip，直接上传高德原包。"
        echo "  This run only did strip -x. Without it, upload AMap's"
        echo "  originals as they are."
    else
        echo "  本次输出与输入内容一致，没有任何改动。"
        echo "  请直接上传高德原包，并更新 README 移除本步骤。"
        echo "  Output is identical to input. Upload AMap's originals and"
        echo "  drop this step from the README."
    fi
    echo "════════════════════════════════════════════════════════════════"
else
    echo "全部处理完成，$OUT_DIR 下的 zip 可上传为 release asset。"
fi

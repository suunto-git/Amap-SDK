# Amap-SDK

[中文](README-CN.md)

AMap's iOS SDK packaged as a Swift Package. The binaries ship as release assets and
`Package.swift` pulls them in through `binaryTarget(url:checksum:)`.

> **The 3DMap asset in this repo's releases is not a verbatim copy of AMap's download.**
> It goes through `patch.sh` before upload (see below). Follow the same flow on every
> upgrade, or the host app will fail to link.

> CocoaPods support has been removed. The old podspecs are still reachable through their
> tags (e.g. `https://raw.githubusercontent.com/suunto-git/Amap-SDK/1.3.1/AMap3DMapKit-ST.podspec`)
> but are no longer maintained — new versions ship as SPM only.

## Package layout

`Package.swift` declares four binary targets plus an empty `AMapSDKLinkage` target.

That empty target exists solely to carry `linkerSettings`. A `binaryTarget` cannot declare
the system libraries and frameworks it needs (`z`, `c++`, `GLKit`, `OpenGLES`, `QuartzCore`
and friends), which the podspecs used to list under `spec.frameworks` / `spec.libraries`.
Moving to SPM left those declarations without a home, so this target became one.

Import the module names — `MAMapKit`, `AMapFoundationKit`, `AMapLocationKit`,
`AMapSearchKit`. `AMapSDK` is the *product* name, **not a module**; `import AMapSDK`
fails with `Unable to find module dependency`.

## ⚠️ Two things the host app must do

**1. Set `-ObjC` explicitly**

MAMapKit alone ships 102 Objective-C categories (Foundation and Search have 34 each).
Categories in a static library define no new link-time symbols, so the linker sees nothing
referencing them and drops the whole object file. The result is **methods missing at
runtime, with no link-time error at all**.

SPM forbids `unsafeFlags` in a package consumed as a dependency, so this cannot be declared
here. Set it on the host target:

```
$(inherited)
-ObjC
```

Keep `$(inherited)` — without it you overwrite linker flags coming from other sources such
as a CocoaPods xcconfig.

**2. Copy `AMap.bundle` to the app bundle root**

MAMapKit builds the path to `AMap.bundle` from `[NSBundle mainBundle]` and then calls
`bundleWithURL:` — the binary references `mainBundle` and `bundleWithURL:` only, never
`bundleWithIdentifier:` or `bundleForClass:`. SPM places the framework and its resources
under `.app/Frameworks/`, while the code itself links statically into the main binary, so
the lookup against mainBundle returns nil:

```
*** Terminating app due to uncaught exception 'NSInvalidArgumentException',
    reason: '*** -[NSBundle initWithURL:]: nil URL argument'
```

Add a **Run Script** phase to the app target, after Embed Frameworks, with
"Based on dependency analysis" unchecked:

```sh
# Lift AMap.bundle out of the embedded framework into the app root.
# MAMapKit locates this bundle through mainBundle and will not find it under Frameworks/.
SRC="${BUILT_PRODUCTS_DIR}/${FRAMEWORKS_FOLDER_PATH}/MAMapKit.framework/AMap.bundle"
DST="${BUILT_PRODUCTS_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"

if [ -d "$SRC" ]; then
    rm -rf "${DST}/AMap.bundle"
    cp -R "$SRC" "${DST}/"
else
    echo "warning: $SRC not found, map resources may fail to load"
fi
```

Reading from the *embedded* framework rather than a path inside this repo is deliberate: it
keeps working now that the package is distributed through `binaryTarget(url:checksum:)`,
where the XCFramework lands in DerivedData and has no stable path.

Only MAMapKit needs this. `AMapSearch.bundle` and `AMapLocation.bundle` also sit inside
their frameworks, but neither binary contains a string that looks them up by name.

---

## ⚠️ Run patch.sh before uploading release assets

MAMapKit 11.x is AMap's new map engine and links nanopb in statically. Only the wrapper
layer got a prefix (`asl_pb_encode` / `asl_pb_decode`); the three core functions in nanopb's
own `pb_encode.c` / `pb_decode.c` / `pb_common.c` keep their original names and are exported
as-is:

```
_pb_ostream_from_buffer   _pb_istream_from_buffer   _pb_release
```

These collide with the nanopb that Firebase links. Both are static libraries and load as a
whole, so linking the host app fails:

```
ld: 3 duplicate symbols
```

`asl_md5_*` and `asl_crc32` from the same batch *are* prefixed, so AMap clearly has an
isolation convention — **this is an oversight, not a design choice**, and a later release may
fix it. When that happens `patch.sh` skips the step and says so in its log.

Affected versions (measured):

| 3DMap version | Bare nanopb symbols |
|---|---|
| 9.2.1 | 0 |
| 9.7.0 (highest 9.x) | 0 |
| 11.1.200 | 3 |
| 11.2.000 | 3 |
| 11.2.100 | 3 |
| 11.3.300 | 3 |

The entire 11.x line is affected, including the latest release.

### What patch.sh does

1. **Demote the nanopb symbols** (required) — `ld -r -unexported_symbols_list` turns the
   three symbols into local ones. Only frameworks that actually export them are touched;
   the rest are skipped.
2. **`strip -x`** (optional, **off by default**, enable with `--strip`) — drops non-global
   symbols. MAMapKit goes from 264M to 130M on disk. It does not affect the exported symbols
   linking needs, but it modifies a binary that otherwise would not need touching, so it is
   off by default.

   Order matters: localize first, strip second. Localizing turns the symbols local and
   stripping then removes them entirely; the reverse order makes the first step a no-op. The
   script enforces this.

### Only process what actually conflicts

**Do not run `patch.sh` over packages with no bare nanopb symbols.** The smaller the
difference between what we publish and what AMap publishes, the easier it is to tell whether
a problem is ours.

Today only **3DMap** needs it. Foundation, Location and Search go straight to the next step.

---

## Release process

### 1. Download and patch

Download the four SDK zips from AMap. Put the 3DMap one in a directory of its own and run
`patch.sh` over it:

```bash
mkdir ~/Downloads/amap-3dmap-only
cp ~/Downloads/AMap_iOS_3DMap_Lib_V11.2.100.zip ~/Downloads/amap-3dmap-only/
./patch.sh ~/Downloads/amap-3dmap-only ~/Downloads/amap-patched
```

### 2. Build the XCFrameworks

Put the patched 3DMap and the three untouched packages in one directory:

```bash
./make-xcframeworks.sh ~/Downloads/amap-all ~/Downloads/amap-xcframeworks
```

AMap only ships `.framework` bundles (no `arm64` simulator slices, and starting with `MAMapKit 11.3.300`, `arm64` device-only) while
`binaryTarget` accepts XCFrameworks only and Xcode evaluates them on iOS Simulator builds too. The script extracts the real `ios-arm64` device slice and pairs each framework with a tiny empty `ios-arm64_x86_64-simulator` static stub (for host apps that guard AMap code with `#if !targetEnvironment(simulator)`), and
also fills in `AMapSearchKit`'s missing `CFBundleIdentifier` — AMap left it out, and SPM
copies the framework into `.app/Frameworks/`, where a valid Info.plist is required.

Before finishing it verifies that the slice identifiers are right, that no bare nanopb
symbols remain (skipping `patch.sh` is caught here) and that the architectures are unchanged.
It then prints an SPM checksum for each zip.

### 3. Publish

1. Update the `url` and `checksum` of the four binary targets in `Package.swift` with the
   values just printed. **Zip output is not deterministic — it embeds timestamps — so
   regenerating produces different checksums. They must match the files you actually
   upload.**
2. Commit, tag with the MAMapKit version (e.g. `11.2.100`), push.
3. Create the release and upload the four `.xcframework.zip` files. Note in the release
   notes what `patch.sh` did this time.

**Never replace an asset under a published tag.** SPM caches downloaded artifacts, so a
machine with a warm cache keeps the old one; and even once the checksum no longer matches,
the symptom is a resolution failure that gives no hint the asset was swapped. Always cut a
new tag.

---

## Version history

| Tag | 3DMap | Foundation | Location | Search | Distribution | patch.sh |
|---|---|---|---|---|---|---|
| 1.2.0 | 9.2.1 | 1.8.2 | 2.8.0 | 9.7.4 | CocoaPods | Not needed (9.2.1 has no conflict) |
| 1.3.0 | 11.2.000 | 1.9.0 (NO_IDFA) | 2.12.0 | 9.8.0 | CocoaPods | **Not applied — the 3DMap asset carries the nanopb conflict and fails to link. Unusable.** |
| 1.3.1 | 11.2.100 | 1.9.1 (NO_IDFA) | 2.12.2 | 9.8.1 | CocoaPods | 3DMap only, three symbols demoted (no strip) |
| 11.2.100 | 11.2.100 | 1.9.1 (NO_IDFA) | 2.12.2 | 9.8.1 | SPM | Same as 1.3.1, additionally packed as XCFrameworks |
| **11.3.300** | 11.3.300 (arm64 + sim stub) | 1.9.5 (NO_IDFA) | 2.12.2 | 9.8.1 | **SPM** | 3DMap only, three symbols demoted (no strip); all four XCFrameworks include empty `ios-arm64_x86_64-simulator` stub slices for simulator builds |
| **11.3.300-spm** | 11.3.300 | 1.9.5 (NO_IDFA) | 2.12.2 | 9.8.1 | **SPM** | Same binaries as 11.3.300, which App Store Connect rejects: the device Info.plists now have `CFBundleShortVersionString` and `MinimumOSVersion` 16.0 |

`1.x.y` was the fork's own numbering from the CocoaPods era and is no longer maintained. SPM
tags follow the MAMapKit version.

The 11.3.300 set's version macros line up:

| Component | Version macro | Requires Foundation ≥ |
|---|---|---|
| MAMapKit 11.3.300 | 11030300 | 10900 |
| AMapLocationKit 2.12.2 | 201202 | 10900 |
| AMapSearchKit 9.8.1 | 90801 | 10900 |
| AMapFoundationKit 1.9.5 | **10905** | — |

Cross-checked: the symbols the three SDKs need from AMapFoundation (26 / 28 / 14
respectively) are all present in 1.9.5.

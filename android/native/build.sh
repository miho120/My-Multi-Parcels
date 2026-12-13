#!/usr/bin/env bash
# Build the shared library for Android or run the bridge tests on Linux x86_64.
set -euo pipefail
cd "$(dirname "$0")"
work=${PARCEL_SWIFT_HOME:-${RUNNER_TEMP:-${XDG_CACHE_HOME:-$HOME/.cache}}/parcel-swift}
mkdir -p "$work"
work="$(cd "$work" && pwd)"
swift_version=6.4.3
sdk=swift-$swift_version-RELEASE_android
base="https://download.swift.org/swift-$swift_version-release"

# Verify each archive before use, and avoid keeping duplicate SDK archives on CI.
download() {
    local output=$1 url=$2 sha=$3
    curl -fsSL --retry 3 "$url" -o "$output"
    echo "$sha  $output" | sha256sum --check
}

if ! command -v swift >/dev/null || [[ "$(swift --version)" != *"swift-$swift_version-RELEASE"* ]]; then
    if [[ ! -x "$work/toolchain/usr/bin/swift" ]]; then
        download "$work/swift.tgz" \
            "$base/ubuntu2404/swift-$swift_version-RELEASE/swift-$swift_version-RELEASE-ubuntu24.04.tar.gz" \
            9456e95bcbf73849dde44c90e94c6e4f747f72b35f70891eb7ea8562a2aea202
        mkdir -p "$work/toolchain"
        tar xzf "$work/swift.tgz" -C "$work/toolchain" --strip-components=1
        rm "$work/swift.tgz"
    fi
    export PATH="$work/toolchain/usr/bin:$PATH"
fi
swift --version
if [[ "$(swift --version)" != *"swift-$swift_version-RELEASE"* ]]; then
    echo "Expected Swift $swift_version. Select a fresh PARCEL_SWIFT_HOME." >&2
    exit 1
fi
if [[ ${1:-} == test ]]; then
    # Exercise the same executor used by JNI on Android. A host JVM doesn't drive
    # DispatchQueue.main either. Use a separate scratch directory for this variant.
    options=(--scratch-path .build/jni-host -Xswiftc -DPARCEL_JNI)
    swift test "${options[@]}"
    output="$(swift build "${options[@]}" --show-bin-path)"
    java_home=${JAVA_HOME:-$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")}
    cc -shared -fPIC -O2 -Wall -Wextra -Werror -I"$java_home/include" -I"$java_home/include/linux" \
        parcel_jni.c -L"$output" -lParcelBridge '-Wl,-rpath,$ORIGIN' -o "$output/libparcel_jni.so"
    exec timeout 60 "$java_home/bin/java" -Djava.library.path="$output" Tests/JNI/NativeBridge.java
fi

if [[ ! -d "$work/$sdk.artifactbundle" ]]; then
    download "$work/android.tgz" \
        "$base/android-sdk/swift-$swift_version-RELEASE/$sdk.artifactbundle.tar.gz" \
        a78839edf4ec161e03b9f1e22a0ef94e565ece3f3ce5c03e3c79246c6b71f0a9
    tar xzf "$work/android.tgz" -C "$work"
    rm "$work/android.tgz"
fi
if ! grep -qs '^Pkg.Revision = 30\.' "${ANDROID_NDK_HOME:-}/source.properties"; then
    export ANDROID_NDK_HOME="$work/android-ndk-r30"
    if [[ ! -f "$ANDROID_NDK_HOME/source.properties" ]]; then
        download "$work/ndk.zip" https://dl.google.com/android/repository/android-ndk-r30-linux.zip \
            753611f410d002cfcd3f3dc2ef49aad532089d3180b436c060a90bf0fcb64df2
        unzip -qo "$work/ndk.zip" -d "$work"
        rm "$work/ndk.zip"
    fi
fi
ndk="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64"
sdk_path="$work/$sdk.artifactbundle/swift-android"
export PATH="$ndk/bin:$PATH"
for abi in ${ANDROID_ABIS:-arm64-v8a x86_64}; do
    case "$abi" in
        arm64-v8a) arch=aarch64 ;;
        x86_64) arch=x86_64 ;;
        *) echo "Unsupported ABI $abi" >&2; exit 1 ;;
    esac
    options=(--swift-sdks-path "$work" --swift-sdk "$sdk" --triple "$arch-unknown-linux-android28" -c release
             --scratch-path .build/android --product ParcelBridge)
    swift build "${options[@]}"
    output="$(swift build "${options[@]}" --show-bin-path)"
    "$ndk/bin/$arch-linux-android28-clang" -shared -fPIC -O2 -Wall -Wextra -Werror \
        -Wl,-soname,libparcel_jni.so,-z,max-page-size=16384,--no-undefined \
        parcel_jni.c -L"$output" -lParcelBridge -o "$output/libparcel_jni.so"
    python3 package_libs.py "../app/src/main/jniLibs/$abi" "$output/libparcel_jni.so" \
        "$output/libParcelBridge.so" "$sdk_path/swift-resources/usr/lib/swift-$arch/android" \
        "$ndk/sysroot/usr/lib/$arch-linux-android/libc++_shared.so"
done

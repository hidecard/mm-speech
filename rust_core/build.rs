//! Android libc++ static-link (CI run 49863507430 root cause).
//!
//! ort-sys defaults to linking `c++_shared` on Android, but nothing
//! stages `libc++_shared.so` into the APK, so `libmm_speech_core.so`
//! died at dlopen on a real phone (v0.3.0: RustLib.init failed, both
//! engines dead). The workflow sets `ORT_CXX_STDLIB=""` so ort-sys
//! emits no stdlib link lib, and libc++ must be static-linked here
//! instead (Mm Cut v0.1.34 proven route for its sidecar binaries —
//! a staged shared STL from a different NDK than the ORT prebuilt
//! also breaks).
//!
//! Why build.rs and not RUSTFLAGS: cargokit sets
//! `CARGO_ENCODED_RUSTFLAGS` for Android builds (libgcc workaround),
//! and cargo gives that variable precedence over
//! `CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS` — verified locally:
//! with both set, only the encoded flags reach rustc. So the
//! workflow's whole-archive RUSTFLAGS were silently dropped and 187
//! `__ndk1` symbols stayed undefined. `cargo:rustc-link-arg` from
//! this build script applies to this crate's cdylib link directly
//! and cannot be overridden that way.
//!
//! The workflow exports `MM_SPEECH_ANDROID_STL_DIR` pointing at the
//! NDK sysroot dir holding `libc++_static.a` / `libc++abi.a`
//! (aarch64-linux-android). No-op on every other target.

use std::path::Path;

fn main() {
    println!("cargo:rerun-if-env-changed=MM_SPEECH_ANDROID_STL_DIR");
    println!("cargo:rerun-if-changed=build.rs");

    let target = std::env::var("TARGET").unwrap_or_default();
    if target != "aarch64-linux-android" {
        return;
    }
    // Without the ORT engine nothing references libc++; plain
    // Android builds of the pure core need no STL link.
    if std::env::var_os("CARGO_FEATURE_ASR_ORT").is_none() {
        return;
    }

    let stl_dir = std::env::var("MM_SPEECH_ANDROID_STL_DIR").unwrap_or_else(|_| {
        panic!(
            "MM_SPEECH_ANDROID_STL_DIR is not set: an Android asr-ort build \
             must static-link libc++ (see rust_core/build.rs). Point it at \
             the NDK sysroot aarch64-linux-android lib dir, as the CI \
             workflow does."
        )
    });

    let dir = Path::new(&stl_dir);
    let cxx_static = dir.join("libc++_static.a");
    let cxxabi = dir.join("libc++abi.a");
    for archive in [&cxx_static, &cxxabi] {
        assert!(
            archive.is_file(),
            "missing {} (MM_SPEECH_ANDROID_STL_DIR={stl_dir})",
            archive.display()
        );
    }

    // Whole-archive so every libc++ symbol the ORT prebuilt
    // references (vtables included) is pulled in regardless of link
    // order; exclude-libs keeps them unexported so they cannot
    // interpose Flutter's own libc++.
    println!("cargo:rustc-link-arg=-Wl,--whole-archive");
    println!("cargo:rustc-link-arg={}", cxx_static.display());
    println!("cargo:rustc-link-arg={}", cxxabi.display());
    let unwind = dir.join("libunwind.a");
    if unwind.is_file() {
        println!("cargo:rustc-link-arg={}", unwind.display());
    }
    println!("cargo:rustc-link-arg=-Wl,--no-whole-archive");
    println!("cargo:rustc-link-arg=-Wl,--exclude-libs,libc++_static.a");
    println!("cargo:rustc-link-arg=-Wl,--exclude-libs,libc++abi.a");
}

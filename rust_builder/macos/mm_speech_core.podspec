#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint mm_speech_core.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'mm_speech_core'
  s.version          = '0.0.1'
  s.summary          = 'A new Flutter FFI plugin project.'
  s.description      = <<-DESC
A new Flutter FFI plugin project.
                       DESC
  s.homepage         = 'http://example.com'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Your Company' => 'email@example.com' }

  # This will ensure the source files in Classes/ are included in the native
  # builds of apps using this FFI plugin. Podspec does not support relative
  # paths, so Classes contains a forwarder C file that relatively imports
  # `../src/*` so that the C sources can be shared among all target platforms.
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency 'FlutterMacOS'

  # ORT (onnxruntime) static archive is C++; libc++ must be linked or the
  # arm64 link fails with undefined std::/___cxa_throw symbols.
  s.libraries = 'c++'
  s.platform = :osx, '11.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version = '5.0'

  s.script_phase = {
    :name => 'Build Rust library',
    # First argument is relative path to the `rust` folder, second is name of rust library
    :script => 'sh "$PODS_TARGET_SRCROOT/../cargokit/build_pod.sh" ../../rust_core mm_speech_core',
    :execution_position => :before_compile,
    :input_files => ['${BUILT_PRODUCTS_DIR}/cargokit_phony'],
    # Let XCode know that the static library referenced in OTHER_LDFLAGS below
    # is created by this build step.
    :output_files => ["${BUILT_PRODUCTS_DIR}/libmm_speech_core.a"],
  }
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    # Flutter.framework does not contain a i386 slice.
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386',
    # Apple Silicon only: ort-sys has no x86_64-apple-darwin prebuilt,
    # so cargokit must not try to build that slice.
    'EXCLUDED_ARCHS[sdk=macosx*]' => 'x86_64',
    'ARCHS[sdk=macosx*]' => 'arm64',
    'VALID_ARCHS[sdk=macosx*]' => 'arm64',
    # Normal archive linking, NOT -force_load: the Rust staticlib contains
    # the ORT static archive members twice, and -force_load pulls both
    # copies, failing the link with duplicate symbols. Nothing in the pod
    # references the Rust entry points at link time (Dart looks them up by
    # name at runtime), so -Wl,-u roots each FRB entry symbol; the linker
    # then pulls each needed archive member (incl. ORT) exactly once.
    'OTHER_LDFLAGS' => '${BUILT_PRODUCTS_DIR}/libmm_speech_core.a -lc++ ' \
      '-Wl,-u,_frb_get_rust_content_hash ' \
      '-Wl,-u,_frb_pde_ffi_dispatcher_primary ' \
      '-Wl,-u,_frb_pde_ffi_dispatcher_sync ' \
      '-Wl,-u,_frb_dart_fn_deliver_output ' \
      '-Wl,-u,_frb_init_frb_dart_api_dl ' \
      '-Wl,-u,_frb_create_shutdown_callback ' \
      '-Wl,-u,_frb_free_wire_sync_rust2dart_dco ' \
      '-Wl,-u,_frb_free_wire_sync_rust2dart_sse ' \
      '-Wl,-u,_frb_dart_opaque_dart2rust_encode ' \
      '-Wl,-u,_frb_dart_opaque_rust2dart_decode ' \
      '-Wl,-u,_frb_dart_opaque_drop_thread_box_persistent_handle ' \
      '-Wl,-u,_frb_rust_vec_u8_new ' \
      '-Wl,-u,_frb_rust_vec_u8_resize ' \
      '-Wl,-u,_frb_rust_vec_u8_free',
  }
end
cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "ai_media.cpp"
  "audio_decode.cpp"
  "call_watcher.cpp"
  "caption_buttons.cpp"
  "flutter_window.cpp"
  "login_item.cpp"
  "rich_clipboard.cpp"
  "screen_capture.cpp"
  "spell_check.cpp"
  "startup_task.cpp"
  "startup_log.cpp"
  "synthetic_keys.cpp"
  "system_region.cpp"
  "system_share.cpp"
  "talk_audio.cpp"
  "talk_device.cpp"
  "main.cpp"
  "meeting_audio.cpp"
  "meeting_control_panel.cpp"
  "meeting_recorder.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "window_bounds.cpp"
  "window_material.cpp"
  "window_placement.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
# FLUTTER_VERSION is pubspec's version verbatim, build metadata included, so
# "1.4.0+5" rather than "1.4.0". Runner.rc puts the release triple on its own
# into ProductVersion, which the update check reads back; see the note there.
# Built here rather than stringised in the .rc so nothing depends on what
# rc.exe's preprocessor supports.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_RELEASE_VERSION=\"${FLUTTER_VERSION_MAJOR}.${FLUTTER_VERSION_MINOR}.${FLUTTER_VERSION_PATCH}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "windowscodecs.lib")
# SetWindowSubclass, for repairing the key messages other programs send.
target_link_libraries(${BINARY_NAME} PRIVATE "comctl32.lib")
# Media Foundation, for decoding a recording into the samples a speech model
# reads and encoding cleaned samples back into a recording. mfreadwrite is the
# source reader and sink writer; mfplat and mfuuid carry the media type GUIDs
# they are configured with; wmcodecdspuuid names the audio resampler.
target_link_libraries(${BINARY_NAME} PRIVATE "mfplat.lib" "mfreadwrite.lib" "mfuuid.lib" "wmcodecdspuuid.lib")
# Meetings: process loopback (ActivateAudioInterfaceAsync, in mmdevapi), the
# sleep and wake notice (powrprof), an app's name from its exe (version) and
# its icon as PNG through a memory stream (shlwapi).
target_link_libraries(${BINARY_NAME} PRIVATE "mmdevapi.lib" "powrprof.lib" "version.lib" "shlwapi.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "strmiids.lib" "avrt.lib")
# The Windows Runtime, for the MSIX package's startup task (startup_task.cpp).
target_link_libraries(${BINARY_NAME} PRIVATE "windowsapp.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

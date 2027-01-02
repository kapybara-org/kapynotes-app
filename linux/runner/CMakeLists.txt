cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "crash_handler.cc"
  "desktop_session.cc"
  "main.cc"
  "meeting_control_panel.cc"
  "my_application.cc"
  "rich_clipboard.cc"
  "system_region.cc"
  "system_shutdown.cc"
  "title_bar.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)
target_link_libraries(${BINARY_NAME} PRIVATE ${CMAKE_DL_LIBS})

# libgcc_s first among the libraries the executable needs. Since Flutter 3.50,
# libflutter_linux_gtk.so exports a C++ unwinder of its own (_Unwind_*), and
# the loader takes each symbol from the first library in that list that has
# it. With the plugins and the engine ahead of libgcc_s, an exception a plugin
# throws is raised by libgcc_s and unwound by the engine's copy, which can't
# read it: the process aborts in std::terminate before the plugin's catch runs
# (the secure storage plugin, whenever the keyring answers with an error or a
# locked keyring's prompt is dismissed). First in the list, libgcc_s's
# unwinder is the one every library uses, as it was before 3.50.
target_link_options(${BINARY_NAME} PRIVATE
  "LINKER:--push-state,--no-as-needed" "-lgcc_s" "LINKER:--pop-state")

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

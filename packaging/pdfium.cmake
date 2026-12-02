# PDFium for the printing plugin, on Linux and Windows.
#
# The plugin downloads PDFium from bblanchon/pdfium-binaries while CMake
# configures, and has no checksum of its own. This file pins the build and
# checks the archive that came down. The hashes are of the release's archives
# (the release publishes none), taken when the pin was set; to move the pin,
# download each archive again and replace the version and every hash.
#
# Include this before the plugins are added, which pins the version, and call
# kapy_verify_pdfium() after generated_plugins.cmake has added them.

set(KAPY_PDFIUM_VERSION "5200")
set(KAPY_PDFIUM_SHA256_linux-x64 "0e68e7f0c7619a5b4a91431fad516d665cc52f0c341d701b21aad71a6c6d41d9")
set(KAPY_PDFIUM_SHA256_linux-arm64 "2a888b49c5474c436da465b223fca1311cf25e542a8070df3d4096f8d6b2df4d")
set(KAPY_PDFIUM_SHA256_win-x64 "8e900c3e5103ae9a3aa7800653e804575c687d132fcfb4deda7bb2ce04aca8d2")

# FORCE, so a build directory configured with another version cannot keep it.
set(PDFIUM_VERSION "${KAPY_PDFIUM_VERSION}" CACHE STRING "Version of pdfium used" FORCE)

# OS is the name pdfium-binaries uses in the archive: linux or win.
function(kapy_verify_pdfium OS)
  set(name "pdfium-${OS}-${PDFIUM_ARCH}")
  if(NOT DEFINED KAPY_PDFIUM_SHA256_${OS}-${PDFIUM_ARCH})
    message(FATAL_ERROR "No pinned SHA-256 for ${name}.tgz in packaging/pdfium.cmake")
  endif()
  file(GLOB_RECURSE archives "${CMAKE_BINARY_DIR}/pdfium-download/${name}.tgz")
  list(LENGTH archives count)
  if(NOT count EQUAL 1)
    message(FATAL_ERROR "Expected one ${name}.tgz under ${CMAKE_BINARY_DIR}/pdfium-download, found ${count}")
  endif()
  file(SHA256 "${archives}" actual)
  if(NOT actual STREQUAL KAPY_PDFIUM_SHA256_${OS}-${PDFIUM_ARCH})
    message(FATAL_ERROR "${name}.tgz does not match its pinned SHA-256\n  expected ${KAPY_PDFIUM_SHA256_${OS}-${PDFIUM_ARCH}}\n  actual   ${actual}")
  endif()
  message(STATUS "PDFium ${KAPY_PDFIUM_VERSION}: ${name}.tgz matches its pinned SHA-256")
  set(license "${CMAKE_BINARY_DIR}/pdfium-src/LICENSE")
  if(NOT EXISTS "${PDFium_LIBRARY}" OR NOT EXISTS "${license}")
    message(FATAL_ERROR "The PDFium library or its LICENSE is missing from ${CMAKE_BINARY_DIR}/pdfium-src")
  endif()
  set(KAPY_PDFIUM_LICENSE "${license}" PARENT_SCOPE)
endfunction()

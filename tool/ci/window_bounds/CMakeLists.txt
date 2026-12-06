cmake_minimum_required(VERSION 3.14)
project(window_bounds_test LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
add_executable(window_bounds_test
  window_bounds_test.cpp
  ../../../windows/runner/window_bounds.cpp
)
target_compile_definitions(window_bounds_test PRIVATE NOMINMAX)
target_link_libraries(window_bounds_test PRIVATE user32)

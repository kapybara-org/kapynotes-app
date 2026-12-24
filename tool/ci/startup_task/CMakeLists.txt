cmake_minimum_required(VERSION 3.14)
project(startup_task_check LANGUAGES CXX)

# C++/WinRT under C++17 pulls in the experimental coroutine header, which
# MSVC now refuses; the app gets past it with the define in windows/CMakeLists.txt.
set(CMAKE_CXX_STANDARD 20)
add_executable(startup_task_check
  startup_task_check.cpp
  ../../../windows/runner/startup_task.cpp
)
target_include_directories(startup_task_check PRIVATE ../../../windows/runner)
target_compile_definitions(startup_task_check PRIVATE NOMINMAX UNICODE _UNICODE)
target_link_libraries(startup_task_check PRIVATE windowsapp)

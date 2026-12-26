# The Windows meeting recorder's check (KAP-1009): see run.ps1.
cmake_minimum_required(VERSION 3.20)
project(meeting_check LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
add_compile_definitions(NOMINMAX UNICODE _UNICODE _CRT_SECURE_NO_WARNINGS)
set(runner ${CMAKE_CURRENT_SOURCE_DIR}/../../../windows/runner)
set(libs ole32 mfplat mfreadwrite mfuuid wmcodecdspuuid mmdevapi powrprof version)
# The app's own recorder, with the app's warnings as errors.
add_library(recorder STATIC ${runner}/meeting_recorder.cpp ${runner}/call_watcher.cpp)
target_compile_options(recorder PRIVATE /W4 /WX /wd4100)
add_executable(check check.cpp)
target_link_libraries(check PRIVATE recorder ${libs})
add_executable(kapyaudio kapyaudio.cpp)
target_link_libraries(kapyaudio PRIVATE ${libs})
# The film's stand-in call, named as a call app would show.
add_executable(Call WIN32 fakecall.cpp)
set_target_properties(Call PROPERTIES LINK_FLAGS "/ENTRY:wmainCRTStartup")
target_link_libraries(Call PRIVATE ${libs} user32 gdi32)

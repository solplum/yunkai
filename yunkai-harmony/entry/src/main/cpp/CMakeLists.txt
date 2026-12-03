cmake_minimum_required(VERSION 3.5.0)
project(yunkai_screen_privacy)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

add_library(yunkai_screen_privacy SHARED avscreen_privacy_napi.cpp)
target_include_directories(yunkai_screen_privacy PRIVATE ${NATIVERENDER_ROOT_PATH})
target_link_libraries(yunkai_screen_privacy PUBLIC
    libace_napi.z.so
    libnative_avscreen_capture.so
    libhilog_ndk.z.so
)

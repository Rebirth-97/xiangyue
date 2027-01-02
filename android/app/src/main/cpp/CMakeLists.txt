cmake_minimum_required(VERSION 3.22.1)
project(xiangyue_dsp LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_library(
    xiangyue_dsp
    SHARED
    jni/NativeAudioBridge.cpp
)

target_include_directories(
    xiangyue_dsp
    PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/dsp
)

target_compile_options(
    xiangyue_dsp
    PRIVATE
    -O3
    -ffast-math
    -fno-exceptions
    -fno-rtti
    -Wall
)

find_library(log-lib log)

target_link_libraries(
    xiangyue_dsp
    ${log-lib}
)

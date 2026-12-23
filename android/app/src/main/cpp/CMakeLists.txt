cmake_minimum_required(VERSION 3.22.1)
project(skynetjni)

add_library(skyengine SHARED IMPORTED)
set_target_properties(skyengine PROPERTIES
    IMPORTED_LOCATION ${CMAKE_SOURCE_DIR}/../jniLibs/${ANDROID_ABI}/libskyengine.so)

add_library(skynetjni SHARED skynet_jni.c)
target_include_directories(skynetjni PRIVATE ${CMAKE_SOURCE_DIR})
find_library(log-lib log)
target_link_libraries(skynetjni skyengine ${log-lib})

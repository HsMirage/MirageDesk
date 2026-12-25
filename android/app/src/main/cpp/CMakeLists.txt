cmake_minimum_required(VERSION 3.22.1)
project(mirage_jni LANGUAGES CXX)

add_library(mirage_jni SHARED mirage_jni.cpp)

target_compile_features(mirage_jni PRIVATE cxx_std_17)

find_library(android-lib android REQUIRED)
find_library(log-lib log REQUIRED)
find_library(dl-lib dl REQUIRED)

target_link_libraries(mirage_jni
    ${android-lib}
    ${log-lib}
    ${dl-lib}
)

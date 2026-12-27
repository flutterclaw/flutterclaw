cmake_minimum_required(VERSION 3.22.1)
project(fcproc CXX)

add_library(fcproc SHARED native_proc.cpp syscall_filter.cpp)
target_compile_features(fcproc PRIVATE cxx_std_17)
target_compile_options(fcproc PRIVATE -Wall -Wextra -Werror -fvisibility=hidden -fno-exceptions -fno-rtti)
target_link_options(fcproc PRIVATE -Wl,-z,max-page-size=16384 -Wl,--gc-sections)

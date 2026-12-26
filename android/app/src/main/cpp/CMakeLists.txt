cmake_minimum_required(VERSION 3.18)
project(ssd_ntfs C)

# libntfs-3g (GPLv2+, see ntfs-3g/COPYING) plus our JNI bridge.
file(GLOB NTFS_SRC ${CMAKE_CURRENT_SOURCE_DIR}/ntfs-3g/libntfs-3g/*.c)
list(REMOVE_ITEM NTFS_SRC ${CMAKE_CURRENT_SOURCE_DIR}/ntfs-3g/libntfs-3g/unix_io.c)

add_library(ssd_ntfs SHARED ${NTFS_SRC} ntfs_bridge.c)
target_include_directories(ssd_ntfs PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}
    ${CMAKE_CURRENT_SOURCE_DIR}/ntfs-3g/include/ntfs-3g)
target_compile_definitions(ssd_ntfs PRIVATE HAVE_CONFIG_H _FILE_OFFSET_BITS=64)
target_compile_options(ssd_ntfs PRIVATE -O2 -w -fvisibility=hidden)
# 16 KB page alignment, required by Google Play for Android 15+ devices.
target_link_options(ssd_ntfs PRIVATE "-Wl,-z,max-page-size=16384")
target_link_libraries(ssd_ntfs log)

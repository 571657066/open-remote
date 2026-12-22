# SPDX-License-Identifier: CPAL-1.0
# OpenRemote original portions only. See THIRD_PARTY.md.
# The contents of this file are subject to the Common Public Attribution License Version
# 1.0 (the "License"); you may not use this file except in compliance with the License.
# You may obtain a copy of the License at https://opensource.org/license/CPAL-1.0. The
# License is based on the Mozilla Public License Version 1.1 but Sections 14 and 15 have
# been added to cover use of software over a computer network and provide for limited
# attribution for the Original Developer. In addition, Exhibit A has been modified to be
# consistent with Exhibit B.
# Software distributed under the License is distributed on an "AS IS" basis, WITHOUT
# WARRANTY OF ANY KIND, either express or implied. See the License for the specific
# language governing rights and limitations under the License.
# The Original Code is OpenRemote (original portions only).
# The Original Developer is not the Initial Developer and is __________. If left blank,
# the Original Developer is the Initial Developer.
# The Initial Developer of the Original Code is pepedd864. All portions of the code
# written by pepedd864 are Copyright (c) 2026 pepedd864. All Rights Reserved.
# Contributor ______________________.

cmake_minimum_required(VERSION 3.16)
project(openremote_linux_worker LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

find_package(Threads REQUIRED)
find_package(ZLIB REQUIRED)
find_package(PkgConfig REQUIRED)

pkg_check_modules(X11 REQUIRED x11 xext xdamage xrandr xtst xfixes)

set(OPENREMOTE_FFMPEG_SDK "" CACHE PATH "Path to LGPL FFmpeg Linux SDK (with include/ and lib/)")
if(NOT OPENREMOTE_FFMPEG_SDK AND DEFINED OPENREMOTE_FFMPEG_DIR)
  set(OPENREMOTE_FFMPEG_SDK "${OPENREMOTE_FFMPEG_DIR}")
endif()

set(WORKER_SOURCES
  linux_ffmpeg.cpp
  linux_x11_capture.cpp
  linux_x11_input.cpp
  linux_x11_cursor.cpp
  linux_x11_clipboard.cpp
  linux_audio.cpp
  linux_worker_main.cpp
)

add_executable(open-remote-linux-worker ${WORKER_SOURCES})
target_include_directories(open-remote-linux-worker PRIVATE
  ${CMAKE_CURRENT_SOURCE_DIR}
  ${X11_INCLUDE_DIRS}
)
target_link_libraries(open-remote-linux-worker PRIVATE
  ${X11_LIBRARIES}
  ZLIB::ZLIB
  Threads::Threads
  ${CMAKE_DL_LIBS}
)
target_compile_options(open-remote-linux-worker PRIVATE
  -Wall -Wextra -Wno-unused-parameter
  ${X11_CFLAGS_OTHER}
)

if(OPENREMOTE_FFMPEG_SDK AND EXISTS "${OPENREMOTE_FFMPEG_SDK}/include/libavcodec/avcodec.h")
  message(STATUS "Using OpenRemote LGPL FFmpeg SDK: ${OPENREMOTE_FFMPEG_SDK}")
  target_compile_definitions(open-remote-linux-worker PRIVATE OPENREMOTE_FFMPEG_SDK=1)
  target_include_directories(open-remote-linux-worker PRIVATE "${OPENREMOTE_FFMPEG_SDK}/include")
else()
  message(WARNING "OPENREMOTE_FFMPEG_SDK not set or missing headers; FFmpeg video encoding disabled at build time")
endif()

enable_testing()
add_executable(linux_worker_test
  linux_worker_test.cpp
  linux_x11_capture.cpp
  linux_x11_cursor.cpp
  linux_x11_input.cpp
  linux_ffmpeg.cpp
)
target_include_directories(linux_worker_test PRIVATE
  ${CMAKE_CURRENT_SOURCE_DIR}
  ${X11_INCLUDE_DIRS}
)
target_link_libraries(linux_worker_test PRIVATE
  ${X11_LIBRARIES}
  ZLIB::ZLIB
  Threads::Threads
  ${CMAKE_DL_LIBS}
)
target_compile_options(linux_worker_test PRIVATE
  -Wall -Wextra -Wno-unused-parameter
  ${X11_CFLAGS_OTHER}
)
if(OPENREMOTE_FFMPEG_SDK AND EXISTS "${OPENREMOTE_FFMPEG_SDK}/include/libavcodec/avcodec.h")
  target_compile_definitions(linux_worker_test PRIVATE OPENREMOTE_FFMPEG_SDK=1)
  target_include_directories(linux_worker_test PRIVATE "${OPENREMOTE_FFMPEG_SDK}/include")
endif()
add_test(NAME linux_worker_test COMMAND linux_worker_test)

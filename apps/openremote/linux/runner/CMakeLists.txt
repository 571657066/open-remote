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

cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

set(NATIVE "${CMAKE_CURRENT_SOURCE_DIR}/../../../../packages/openremote_native/linux")
set(SDK "$ENV{OPENREMOTE_FFMPEG_DIR}")
if(NOT SDK)
  set(SDK "${NATIVE}/../../../.build/linux-ffmpeg/out")
endif()
if(NOT EXISTS "${SDK}/include/libavcodec/avcodec.h")
  message(FATAL_ERROR "Run scripts/build-linux-ffmpeg.sh or set OPENREMOTE_FFMPEG_DIR")
endif()
pkg_check_modules(MEDIA REQUIRED IMPORTED_TARGET epoxy libdrm libva opus)
target_compile_features(${BINARY_NAME} PRIVATE cxx_std_17)
target_sources(${BINARY_NAME} PRIVATE desktop.cc "${NATIVE}/linux_viewer.cpp"
  "${NATIVE}/linux_microphone.cpp" "${NATIVE}/linux_microphone_channel.cpp")
target_include_directories(${BINARY_NAME} PRIVATE "${NATIVE}" "${SDK}/include")
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::MEDIA ${CMAKE_DL_LIBS}
  "${SDK}/lib/libavcodec.so" "${SDK}/lib/libavutil.so" "${SDK}/lib/libswscale.so")
set_target_properties(${BINARY_NAME} PROPERTIES INSTALL_RPATH "$ORIGIN/lib;$ORIGIN/ffmpeg/lib")

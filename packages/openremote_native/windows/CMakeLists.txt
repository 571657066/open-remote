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

# The Flutter tooling requires that developers have a version of Visual Studio
# installed that includes CMake 3.14 or later. You should not increase this
# version, as doing so will cause the plugin to fail to compile for some
# customers of the plugin.
cmake_minimum_required(VERSION 3.14)

# Project-level configuration.
set(PROJECT_NAME "openremote_native")
project(${PROJECT_NAME} LANGUAGES CXX)

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# This value is used when generating builds using this plugin, so it must
# not be changed
set(PLUGIN_NAME "openremote_native_plugin")

# Any new source files that you add to the plugin should be added here.
list(APPEND PLUGIN_SOURCES
  "openremote_native_plugin.cpp"
  "openremote_native_plugin.h"
  "keyboard_hook.h"
  "remote_sas.h"
  "remote_channel.cpp"
  "remote_clipboard.cpp"
  "remote_clipboard.h"
  "remote_channel.h"
  "remote_channel_internal.h"
  "remote_process.cpp"
  "remote_viewer_session.cpp"
  "remote_viewer_session.h"
  "viewer_texture_notification.h"
  "decoded_picture.h"
  "remote_picture_surface.cpp"
  "remote_picture_surface.h"
  "viewer_picture_output.cpp"
  "viewer_picture_output.h"
  "remote_desk_link.cpp"
  "remote_desk_link.h"
  "remote_apps.cpp"
  "remote_apps.h"
  "remote_host_session.cpp"
  "remote_host_media.cpp"
  "remote_host_session.h"
  "remote_input.h"
  "remote_json.h"
  "remote_media.h"
  "remote_media_internal.h"
  "remote_video_surfaces.cpp"
  "remote_video_decoder.cpp"
  "remote_video_encoder.cpp"
  "encoder_guard.h"
  "remote_amd_amf.cpp"
  "remote_nvenc.cpp"
  "remote_nvenc.h"
  "remote_ffmpeg.cpp"
  "remote_screen_capture.cpp"
  "capture_backend_policy.h"
  "remote_display_modes.cpp"
  "remote_pipe.h"
  "remote_session.h"
  "remote_audio.cpp"
  "remote_audio.h"
  "remote_microphone_codec.h"
  "remote_microphone_defaults.h"
  "remote_display.h"
  "remote_virtual_displays.cpp"
  "remote_wgc.cpp"
  "remote_window_capture.cpp"
  "remote_window_capture.h"
  "remote_window_viewer.h"
  "remote_cursor_win.h"
  "remote_wgc.h"
)

# libopus for system sound (built from source, linked statically).
include(FetchContent)
set(OPUS_BUILD_SHARED_LIBRARY OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_PROGRAMS OFF CACHE BOOL "" FORCE)
set(OPUS_INSTALL_PKG_CONFIG_MODULE OFF CACHE BOOL "" FORCE)
set(OPUS_INSTALL_CMAKE_CONFIG_MODULE OFF CACHE BOOL "" FORCE)
# libopus installs itself unconditionally; keep that inside the build tree
# (the app's install prefix is a generator expression it cannot use).
set(CMAKE_INSTALL_LIBDIR "${CMAKE_CURRENT_BINARY_DIR}/opus-install/lib")
set(CMAKE_INSTALL_INCLUDEDIR "${CMAKE_CURRENT_BINARY_DIR}/opus-install/include")
FetchContent_Declare(opus
  URL https://downloads.xiph.org/releases/opus/opus-1.5.2.tar.gz
  URL_HASH SHA256=65c1d2f78b9f2fb20082c38cbe47c951ad5839345876e46941612ee87f9a7ce1
)
FetchContent_MakeAvailable(opus)

# Define the plugin library target. Its name must not be changed (see comment
# on PLUGIN_NAME above).
add_library(${PLUGIN_NAME} SHARED
  "include/openremote_native/open_remote_native_plugin_c_api.h"
  "openremote_native_plugin_c_api.cpp"
  ${PLUGIN_SOURCES}
)

# Apply a standard set of build settings that are configured in the
# application-level CMakeLists.txt. This can be removed for plugins that want
# full control over build settings.
apply_standard_settings(${PLUGIN_NAME})
# C++/WinRT uses standard coroutines with C++20.
target_compile_features(${PLUGIN_NAME} PRIVATE cxx_std_20)

# Symbols are hidden by default to reduce the chance of accidental conflicts
# between plugins. This should not be removed; any symbols that should be
# exported should be explicitly exported with the FLUTTER_PLUGIN_EXPORT macro.
set_target_properties(${PLUGIN_NAME} PROPERTIES
  CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(${PLUGIN_NAME} PRIVATE FLUTTER_PLUGIN_IMPL)

# Source include directories and library dependencies. Add any plugin-specific
# dependencies here.
target_include_directories(${PLUGIN_NAME} INTERFACE
  "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter flutter_wrapper_plugin wlanapi dbghelp psapi advapi32 bcrypt comctl32 crypt32 shell32 dwmapi imm32 pdh windowscodecs ole32 oleaut32
  mfplat mfuuid wmcodecdspuuid strmiids d3d11 dxgi iphlpapi windowsapp winmm wtsapi32 version opus)
# Pixel and sample arithmetic narrows on purpose.
target_compile_options(${PLUGIN_NAME} PRIVATE /wd4244 /wd4267 /utf-8)
target_compile_definitions(${PLUGIN_NAME} PRIVATE NOMINMAX)

# The SYSTEM desktop helper (lock screen, UAC): the same capture and input
# code in a small console-less program, started by the OpenRemote service.
add_executable(openremote_desk WIN32
  "openremote_desk.cpp"
  "remote_screen_capture.cpp"
  "capture_backend_policy.h"
  "remote_video_encoder.cpp"
  "encoder_guard.h"
  "remote_amd_amf.cpp"
  "remote_nvenc.cpp"
  "remote_nvenc.h"
  "remote_ffmpeg.cpp"
  "remote_wgc.cpp"
)
set_target_properties(openremote_desk PROPERTIES
  OUTPUT_NAME "OpenRemoteDesktopHelper"
  LINK_FLAGS "/ENTRY:wmainCRTStartup")
apply_standard_settings(openremote_desk)
target_compile_features(openremote_desk PRIVATE cxx_std_20)
target_include_directories(openremote_desk PRIVATE
  $<TARGET_PROPERTY:flutter_wrapper_plugin,INTERFACE_INCLUDE_DIRECTORIES>)
# Reading the wrapper include path does not wait for Flutter to generate it.
add_dependencies(openremote_desk flutter_assemble)
target_link_libraries(openremote_desk PRIVATE shell32 ole32 user32 gdi32 dwmapi mfplat mfuuid wmcodecdspuuid strmiids d3d11 dxgi
  windowsapp winmm advapi32 netapi32 oleaut32 wtsapi32)
target_compile_options(openremote_desk PRIVATE /wd4244 /wd4267 /utf-8)
target_compile_definitions(openremote_desk PRIVATE NOMINMAX)
# SYSTEM: AMD's headers do not pass our warning level.
foreach(encoder_target IN ITEMS ${PLUGIN_NAME} openremote_desk)
  target_include_directories(${encoder_target} SYSTEM PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/amf"
    "${CMAKE_CURRENT_SOURCE_DIR}/nvenc")
  # Dynamically loaded LGPL FFmpeg headers (bundled in official releases via OPENREMOTE_FFMPEG_SDK_DIR).
  if(DEFINED ENV{OPENREMOTE_FFMPEG_SDK_DIR} AND NOT "$ENV{OPENREMOTE_FFMPEG_SDK_DIR}" STREQUAL "")
    file(TO_CMAKE_PATH "$ENV{OPENREMOTE_FFMPEG_SDK_DIR}" ffmpeg_sdk)
    target_include_directories(${encoder_target} SYSTEM PRIVATE "${ffmpeg_sdk}/include"
      "${CMAKE_CURRENT_SOURCE_DIR}")  # FFmpeg includes <AMF/core/...>
    target_compile_definitions(${encoder_target} PRIVATE OPENREMOTE_FFMPEG_SDK)
  endif()
endforeach()
add_dependencies(${PLUGIN_NAME} openremote_desk)

# List of absolute paths to libraries that should be bundled with the plugin.
# This list could contain prebuilt libraries, or libraries created by an
# external build triggered from this build file.
set(openremote_native_bundled_libraries
  "$<TARGET_FILE:openremote_desk>"
  PARENT_SCOPE
)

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

#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint openremote_native.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'openremote_native'
  s.version          = '0.0.1'
  s.summary          = 'Native window materials (Liquid Glass, vibrancy, Mica) and the iOS 26 tab bar for OpenRemote.'
  s.description      = <<-DESC
Native window materials (Liquid Glass, vibrancy, Mica) and the iOS 26 tab bar for OpenRemote.
                       DESC
  s.homepage         = 'https://github.com/pepedd864/open-remote'
  s.license          = { :type => 'CPAL-1.0', :file => '../LICENSE' }
  s.author           = 'pepedd864'
  s.source           = { :path => '.' }
  s.source_files = 'openremote_native/Sources/openremote_native/**/*'
  s.dependency 'Flutter'
  s.platform = :ios, '13.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.9'

  # If your plugin requires a privacy manifest, for example if it uses any
  # required reason APIs, update the PrivacyInfo.xcprivacy file to describe your
  # plugin's privacy impact, and then uncomment this line. For more information,
  # see https://developer.apple.com/documentation/bundleresources/privacy_manifest_files
  # s.resource_bundles = {'openremote_native_privacy' => ['openremote_native/Sources/openremote_native/PrivacyInfo.xcprivacy']}
end

// SPDX-License-Identifier: CPAL-1.0
// OpenRemote original portions only. See THIRD_PARTY.md.
// The contents of this file are subject to the Common Public Attribution License Version
// 1.0 (the "License"); you may not use this file except in compliance with the License.
// You may obtain a copy of the License at https://opensource.org/license/CPAL-1.0. The
// License is based on the Mozilla Public License Version 1.1 but Sections 14 and 15 have
// been added to cover use of software over a computer network and provide for limited
// attribution for the Original Developer. In addition, Exhibit A has been modified to be
// consistent with Exhibit B.
// Software distributed under the License is distributed on an "AS IS" basis, WITHOUT
// WARRANTY OF ANY KIND, either express or implied. See the License for the specific
// language governing rights and limitations under the License.
// The Original Code is OpenRemote (original portions only).
// The Original Developer is not the Initial Developer and is __________. If left blank,
// the Original Developer is the Initial Developer.
// The Initial Developer of the Original Code is pepedd864. All portions of the code
// written by pepedd864 are Copyright (c) 2026 pepedd864. All Rights Reserved.
// Contributor ______________________.

import java.security.KeyStore
import java.security.MessageDigest
import java.util.HexFormat

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Use the key that signed the installed release across workstations and SDK workspaces.
fun signingEnvironment(name: String) =
    providers.environmentVariable("OPENREMOTE_ANDROID_$name")

val releaseKeystore = file(
    signingEnvironment("KEYSTORE")
        .orElse("${System.getProperty("user.home")}/.android/debug.keystore").get()
)
val releaseStorePassword = signingEnvironment("STORE_PASSWORD").orElse("android").get()
val releaseKeyAlias = signingEnvironment("KEY_ALIAS").orElse("androiddebugkey").get()
val releaseKeyPassword = signingEnvironment("KEY_PASSWORD").orElse("android").get()
val releaseCertificate = signingEnvironment("CERT_SHA256")
    .orElse("0eba4031619fc869d28bb9a9586705776a5f53a4efc2c317014020fd72e14400").get().lowercase()

val verifyReleaseSigningIdentity by tasks.registering {
    doLast {
        check(releaseKeystore.isFile) { "OpenRemote release keystore is missing: $releaseKeystore" }
        val keystore = KeyStore.getInstance(releaseKeystore, releaseStorePassword.toCharArray())
        check(keystore.isKeyEntry(releaseKeyAlias)) { "The OpenRemote release key alias is unavailable" }
        val digest = MessageDigest.getInstance("SHA-256").digest(keystore.getCertificate(releaseKeyAlias).encoded)
        check(HexFormat.of().formatHex(digest) == releaseCertificate) {
            "OpenRemote release signing certificate does not match the expected SHA-256"
        }
    }
}

tasks.matching { it.name == "preReleaseBuild" || it.name == "validateSigningRelease" }.configureEach {
    dependsOn(verifyReleaseSigningIdentity)
}

android {
    namespace = "org.openremote.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "org.openremote.app"
        manifestPlaceholders["appLabel"] = "@string/app_name"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    val releaseSigning = signingConfigs.create("stableRelease") {
        storeFile = releaseKeystore
        storePassword = releaseStorePassword
        keyAlias = releaseKeyAlias
        keyPassword = releaseKeyPassword
    }
    buildTypes {
        release {
            signingConfig = releaseSigning
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

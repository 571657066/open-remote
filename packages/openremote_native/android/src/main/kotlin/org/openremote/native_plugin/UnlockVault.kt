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

package org.openremote.native_plugin

import android.content.Context
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.hardware.fingerprint.FingerprintManager
import android.os.Build
import android.os.CancellationSignal
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal class UnlockVault(private val context: Context) {
    private var prompt: CancellationSignal? = null

    fun dispose() {
        prompt?.cancel()
    }

    @Suppress("DEPRECATION")
    private fun strongBiometrics(): Boolean = when {
        Build.VERSION.SDK_INT >= 30 -> context.getSystemService(BiometricManager::class.java)
            ?.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG) == BiometricManager.BIOMETRIC_SUCCESS
        Build.VERSION.SDK_INT >= 28 -> {
            val fingerprints = context.getSystemService(FingerprintManager::class.java)
            fingerprints?.isHardwareDetected == true && fingerprints.hasEnrolledFingerprints()
        }
        else -> false
    }

    private fun keyStore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    fun handle(method: String, args: Map<*, *>, result: MethodChannel.Result) {
        if (method == "unlockVaultBiometrics") {
            result.success(strongBiometrics())
            return
        }
        val slot = args["slot"] as? String
        if (slot == null || runCatching { UUID.fromString(slot).toString() }.getOrNull() != slot) {
            result.success(false)
            return
        }
        val verify = args["verify"] == true
        val alias = "OpenRemote.SessionUnlock.$slot"
        val file = AtomicFile(File(context.noBackupFilesDir, alias))
        try {
            when (method) {
                "unlockVaultDelete" -> {
                    keyStore().deleteEntry(alias)
                    file.delete()
                    result.success(true)
                }
                "unlockVaultWrite" -> {
                    val secret = (args["secret"] as? String)?.toByteArray()
                    if (secret == null || secret.isEmpty() || secret.size > 384 || (verify && !strongBiometrics())) {
                        secret?.fill(0)
                        result.success(false)
                        return
                    }
                    if (keyStore().containsAlias(alias)) {
                        secret.fill(0)
                        result.success(false)
                        return
                    }
                    try {
                        val key = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
                        key.init(keySpec(alias, verify))
                        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                        cipher.init(Cipher.ENCRYPT_MODE, key.generateKey())
                        useCipher(cipher, verify, args) { authorized ->
                            val saved = runCatching {
                                check(authorized != null && authorized.iv.size == 12)
                                val sealed = authorized.iv + authorized.doFinal(secret)
                                val stream = file.startWrite()
                                try {
                                    stream.write(sealed)
                                    file.finishWrite(stream)
                                } catch (failure: Exception) {
                                    file.failWrite(stream)
                                    throw failure
                                }
                            }.isSuccess
                            secret.fill(0)
                            if (!saved) runCatching { keyStore().deleteEntry(alias) }
                            result.success(saved)
                        }
                    } catch (_: Exception) {
                        secret.fill(0)
                        runCatching { keyStore().deleteEntry(alias) }
                        result.success(false)
                    }
                }
                "unlockVaultRead" -> {
                    val sealed = file.readFully()
                    val key = keyStore().getKey(alias, null) as? SecretKey
                    if (sealed.size !in 29..412 || key == null) {
                        result.success(null)
                        return
                    }
                    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                    cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, sealed, 0, 12))
                    useCipher(cipher, verify, args) { authorized ->
                        val value = runCatching {
                            authorized?.doFinal(sealed, 12, sealed.size - 12)?.let { bytes ->
                                try { bytes.toString(Charsets.UTF_8) } finally { bytes.fill(0) }
                            }
                        }.getOrNull()
                        result.success(value)
                    }
                }
                else -> result.notImplemented()
            }
        } catch (_: Exception) {
            result.success(if (method == "unlockVaultRead") null else false)
        }
    }

    @Suppress("DEPRECATION")
    private fun keySpec(alias: String, verify: Boolean): KeyGenParameterSpec {
        val builder = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setUserAuthenticationRequired(verify)
        if (verify) {
            builder.setInvalidatedByBiometricEnrollment(true)
            if (Build.VERSION.SDK_INT >= 30) {
                builder.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
            } else {
                builder.setUserAuthenticationValidityDurationSeconds(-1)
            }
        }
        return builder.build()
    }

    private fun useCipher(
        cipher: Cipher,
        verify: Boolean,
        args: Map<*, *>,
        complete: (Cipher?) -> Unit,
    ) {
        if (!verify) {
            complete(cipher)
            return
        }
        if (Build.VERSION.SDK_INT < 28 || prompt != null || !strongBiometrics()) {
            complete(null)
            return
        }
        val signal = CancellationSignal()
        val executor = context.mainExecutor
        val builder = BiometricPrompt.Builder(context)
            .setTitle(args["prompt"] as? String ?: "Unlock remote device")
            .setNegativeButton(args["cancel"] as? String ?: "Cancel", executor) { _, _ -> signal.cancel() }
        if (Build.VERSION.SDK_INT >= 30) {
            builder.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
        }
        prompt = signal
        try {
            builder.build().authenticate(
                BiometricPrompt.CryptoObject(cipher), signal, executor,
                object : BiometricPrompt.AuthenticationCallback() {
                    private fun finish(authorized: Cipher?) {
                        if (prompt !== signal) return
                        prompt = null
                        complete(authorized)
                    }
                    override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                        finish(result.cryptoObject?.cipher)
                    }
                    override fun onAuthenticationError(code: Int, message: CharSequence) {
                        finish(null)
                    }
                },
            )
        } catch (_: Exception) {
            prompt = null
            complete(null)
        }
    }
}

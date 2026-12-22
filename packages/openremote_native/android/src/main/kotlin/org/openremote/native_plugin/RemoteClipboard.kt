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

import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.MatrixCursor
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import android.util.Base64
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileNotFoundException
import java.util.UUID

internal object RemoteClipboard {
    private const val imageLimit = 8 * 1024 * 1024
    private const val textLimit = 128 * 1024
    private const val pixelLimit = 40_000_000L

    private fun clipboard(context: Context) = context.getSystemService(ClipboardManager::class.java)

    fun revision(context: Context): String? = runCatching {
        val manager = clipboard(context)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.primaryClipDescription?.timestamp?.toString() ?: "empty"
        } else {
            val clip = manager.primaryClip
            if (clip == null || clip.itemCount == 0) "empty" else {
                val item = clip.getItemAt(0)
                "${item.text?.toString()?.hashCode()}-${item.uri?.hashCode()}"
            }
        }
    }.getOrNull()

    fun read(context: Context): Map<String, String>? = runCatching {
        val manager = clipboard(context)
        val clip = manager.primaryClip ?: return null
        if (clip.itemCount == 0) return null
        val item = clip.getItemAt(0)
        val uri = item.uri
        val resolver = context.contentResolver
        if (uri?.scheme == "content" && resolver.getType(uri)?.startsWith("image/") == true) {
            val bytes = resolver.openInputStream(uri)?.use { stream ->
                val out = ByteArrayOutputStream()
                val buffer = ByteArray(16 * 1024)
                while (true) {
                    val count = stream.read(buffer)
                    if (count <= 0) break
                    if (out.size() + count > imageLimit) return null
                    out.write(buffer, 0, count)
                }
                out.toByteArray()
            } ?: return null
            val options = bounds(bytes)
            if (!validDimensions(options)) return null
            val png = if (options.outMimeType == "image/png") bytes else {
                val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return null
                try {
                    val output = ByteArrayOutputStream()
                    if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, output) || output.size() > imageLimit) {
                        return null
                    }
                    output.toByteArray()
                } finally {
                    bitmap.recycle()
                }
            }
            return item("image/png", png)
        }
        val text = item.text?.toString() ?: return null
        val bytes = text.toByteArray(Charsets.UTF_8)
        if (bytes.isEmpty() || bytes.size > textLimit || '\u0000' in text) return null
        item("text/plain", bytes)
    }.getOrNull()

    fun write(context: Context, value: Map<*, *>): String? = runCatching {
        val format = value["format"] as? String ?: return null
        val encoded = value["data"] as? String ?: return null
        if (encoded.length > (imageLimit + 2) / 3 * 4) return null
        val bytes = Base64.decode(encoded, Base64.DEFAULT)
        val manager = clipboard(context)
        val expected = value["expectedRevision"] as? String
        if (expected != null && expected != revision(context)) return null
        when (format) {
            "text/plain" -> {
                if (bytes.isEmpty() || bytes.size > textLimit) return null
                val text = bytes.toString(Charsets.UTF_8)
                if ('\u0000' in text) return null
                manager.setPrimaryClip(ClipData.newPlainText(null, text))
            }
            "image/png" -> {
                if (bytes.isEmpty() || bytes.size > imageLimit) return null
                val options = bounds(bytes)
                if (options.outMimeType != "image/png" || !validDimensions(options)) return null
                val directory = directory(context)
                if (!directory.isDirectory && !directory.mkdirs()) return null
                val image = File(directory, "${UUID.randomUUID()}.png")
                try {
                    image.writeBytes(bytes)
                    if (expected != null && expected != revision(context)) {
                        image.delete()
                        return null
                    }
                    val uri = Uri.Builder().scheme("content").authority(authority(context)).appendPath(image.name).build()
                    manager.setPrimaryClip(ClipData.newUri(context.contentResolver, "Open Remote", uri))
                } catch (e: Exception) {
                    image.delete()
                    throw e
                }
                directory.listFiles()?.filter { it != image }?.sortedByDescending { it.lastModified() }
                    ?.drop(3)?.forEach { it.delete() }
            }
            else -> return null
        }
        revision(context)
    }.getOrNull()

    private fun item(format: String, bytes: ByteArray) =
        mapOf("format" to format, "data" to Base64.encodeToString(bytes, Base64.NO_WRAP))

    private fun bounds(bytes: ByteArray) = BitmapFactory.Options().apply {
        inJustDecodeBounds = true
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, this)
    }

    private fun validDimensions(options: BitmapFactory.Options) =
        options.outWidth > 0 && options.outHeight > 0 && options.outWidth.toLong() * options.outHeight <= pixelLimit

    fun directory(context: Context) = File(context.cacheDir, "openremote-clipboard")
    fun authority(context: Context) = "${context.packageName}.openremote.clipboard"
}

/** Serves only the read-only, individually granted PNG URI put on the clipboard. */
class ClipboardImageProvider : ContentProvider() {
    private val imageName = Regex("[0-9a-f-]{36}\\.png")

    override fun onCreate() = true

    private fun file(uri: Uri): File? {
        val app = context ?: return null
        val name = uri.pathSegments.singleOrNull() ?: return null
        if (uri.authority != RemoteClipboard.authority(app) || !imageName.matches(name)) return null
        return File(RemoteClipboard.directory(app), name).takeIf { it.isFile }
    }

    override fun getType(uri: Uri) = if (file(uri) != null) "image/png" else null

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        val image = file(uri)
        if (mode != "r" || image == null) throw FileNotFoundException()
        return ParcelFileDescriptor.open(image, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun query(
        uri: Uri, projection: Array<out String>?, selection: String?,
        selectionArgs: Array<out String>?, sortOrder: String?,
    ): MatrixCursor? {
        val image = file(uri) ?: return null
        val columns = projection ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        return MatrixCursor(columns).apply {
            addRow(columns.map {
                when (it) {
                    OpenableColumns.DISPLAY_NAME -> "Open Remote.png"
                    OpenableColumns.SIZE -> image.length()
                    else -> null
                }
            })
        }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?) = 0
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0
}

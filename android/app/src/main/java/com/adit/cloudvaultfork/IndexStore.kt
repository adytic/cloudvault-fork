package com.adit.cloudvaultfork

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File

val appJson = Json {
    ignoreUnknownKeys = true
    explicitNulls = false
    encodeDefaults = true
}

/** Direktori data lokal di penyimpanan internal app. */
class LocalFiles(context: Context) {
    val baseDir: File = File(context.filesDir, "cloudvault").apply { mkdirs() }
    val thumbsDir: File = File(baseDir, "thumbs").apply { mkdirs() }
    val downloadsDir: File = File(baseDir, "downloads").apply { mkdirs() }
    val downloadPartsDir: File = File(downloadsDir, "parts").apply { mkdirs() }
    val stagingDir: File = File(baseDir, "staging").apply { mkdirs() }
    val shareInboxDir: File = File(baseDir, "share-inbox").apply { mkdirs() }
    val indexFile: File = File(baseDir, "index.json")
    val foldersFile: File = File(baseDir, "folders.json")
    val botsFile: File = File(baseDir, "bots.json")

    fun cacheSizeBytes(): Long {
        fun dirSize(dir: File): Long {
            var total = 0L
            dir.listFiles()?.forEach { total += if (it.isDirectory) dirSize(it) else it.length() }
            return total
        }
        return dirSize(thumbsDir) + dirSize(downloadsDir)
    }

    fun clearCache() {
        thumbsDir.listFiles()?.forEach { it.deleteRecursively() }
        downloadsDir.listFiles()?.forEach { it.deleteRecursively() }
        thumbsDir.mkdirs(); downloadsDir.mkdirs(); downloadPartsDir.mkdirs()
    }
}

object ThumbnailMaker {
    fun save(bitmap: Bitmap, itemId: String, thumbsDir: File): String? {
        return try {
            val name = "$itemId.jpg"
            val out = File(thumbsDir, name)
            out.outputStream().buffered().use { stream ->
                bitmap.compress(Bitmap.CompressFormat.JPEG, 80, stream)
            }
            name
        } catch (_: Exception) { null }
    }

    fun fromImageFile(file: File): Bitmap? {
        return try {
            val options = BitmapFactory.Options().apply { inSampleSize = 2 }
            BitmapFactory.decodeFile(file.absolutePath, options)?.let { downscale(it, 600) }
        } catch (_: Exception) { null }
    }

    fun fromVideoFile(file: File): Bitmap? {
        return try {
            val retriever = MediaMetadataRetriever()
            try {
                retriever.setDataSource(file.absolutePath)
                val durationUs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
                val candidates = listOf(0L, 500_000L, 1_000_000L, durationUs / 2 * 1000)
                for (timeUs in candidates) {
                    val frame = retriever.getFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    if (frame != null) return downscale(frame, 600)
                }
                null
            } finally {
                try { retriever.release() } catch (_: Exception) { }
            }
        } catch (_: Exception) { null }
    }

    fun downscale(bitmap: Bitmap, maxSide: Int): Bitmap {
        val longest = maxOf(bitmap.width, bitmap.height)
        if (longest <= maxSide) return bitmap
        val scale = maxSide.toFloat() / longest
        return Bitmap.createScaledBitmap(bitmap, (bitmap.width * scale).toInt(), (bitmap.height * scale).toInt(), true)
    }
}

fun atomicWrite(file: File, text: String) {
    val tmp = File(file.parentFile, file.name + ".tmp")
    tmp.writeText(text, Charsets.UTF_8)
    if (file.exists()) file.delete()
    tmp.renameTo(file)
}

fun loadItems(file: File): List<VaultItem> {
    if (!file.exists()) return emptyList()
    return try {
        appJson.decodeFromString<List<VaultItem>>(file.readText())
    } catch (_: Exception) { emptyList() }
}

fun loadFolders(file: File): List<VaultFolder> {
    if (!file.exists()) return emptyList()
    return try {
        appJson.decodeFromString<List<VaultFolder>>(file.readText())
    } catch (_: Exception) { emptyList() }
}

fun loadBots(file: File): List<BotAccount> {
    if (!file.exists()) return emptyList()
    return try {
        appJson.decodeFromString<List<BotAccount>>(file.readText())
    } catch (_: Exception) { emptyList() }
}

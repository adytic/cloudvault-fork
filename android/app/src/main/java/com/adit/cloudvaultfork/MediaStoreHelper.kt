package com.adit.cloudvaultfork

import android.content.ContentUris
import android.content.Context
import android.net.Uri
import android.provider.MediaStore
import java.io.File

data class MediaAsset(
    val id: String,
    val uri: Uri,
    val fileName: String,
    val dateAdded: Long,
    val isVideo: Boolean,
    val durationMs: Long = 0,
    val size: Long = 0,
)

data class PreparedSource(
    val file: File,
    val motionVideoFile: File? = null,
    val durationSeconds: Double? = null,
)

object MediaStoreHelper {
    fun queryAssets(context: Context, onlyImages: Boolean = false): List<MediaAsset> {
        val assets = mutableListOf<MediaAsset>()
        val imageUri = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        val imageProjection = arrayOf(
            MediaStore.Images.Media._ID,
            MediaStore.Images.Media.DISPLAY_NAME,
            MediaStore.Images.Media.DATE_ADDED,
            MediaStore.Images.Media.SIZE,
        )
        context.contentResolver.query(imageUri, imageProjection, null, null, "${MediaStore.Images.Media.DATE_ADDED} DESC")?.use { cursor ->
            val idCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media._ID)
            val nameCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DISPLAY_NAME)
            val dateCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DATE_ADDED)
            val sizeCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.SIZE)
            while (cursor.moveToNext()) {
                val id = cursor.getLong(idCol)
                assets.add(
                    MediaAsset(
                        id = "image:$id",
                        uri = ContentUris.withAppendedId(imageUri, id),
                        fileName = cursor.getString(nameCol) ?: "IMG_$id.jpg",
                        dateAdded = cursor.getLong(dateCol) * 1000,
                        isVideo = false,
                        size = cursor.getLong(sizeCol),
                    )
                )
            }
        }
        if (!onlyImages) {
            val videoUri = MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            val videoProjection = arrayOf(
                MediaStore.Video.Media._ID,
                MediaStore.Video.Media.DISPLAY_NAME,
                MediaStore.Video.Media.DATE_ADDED,
                MediaStore.Video.Media.SIZE,
                MediaStore.Video.Media.DURATION,
            )
            context.contentResolver.query(videoUri, videoProjection, null, null, "${MediaStore.Video.Media.DATE_ADDED} DESC")?.use { cursor ->
                val idCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media._ID)
                val nameCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media.DISPLAY_NAME)
                val dateCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media.DATE_ADDED)
                val sizeCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media.SIZE)
                val durCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media.DURATION)
                while (cursor.moveToNext()) {
                    val id = cursor.getLong(idCol)
                    assets.add(
                        MediaAsset(
                            id = "video:$id",
                            uri = ContentUris.withAppendedId(videoUri, id),
                            fileName = cursor.getString(nameCol) ?: "VID_$id.mp4",
                            dateAdded = cursor.getLong(dateCol) * 1000,
                            isVideo = true,
                            durationMs = cursor.getLong(durCol),
                            size = cursor.getLong(sizeCol),
                        )
                    )
                }
            }
        }
        return assets.sortedByDescending { it.dateAdded }
    }

    fun assetUri(localIdentifier: String): Uri? {
        val parts = localIdentifier.split(":")
        if (parts.size != 2) return null
        val id = parts[1].toLongOrNull() ?: return null
        return if (parts[0] == "video") ContentUris.withAppendedId(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, id)
        else ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
    }

    /**
     * Salin file asli dari MediaStore ke staging, streaming. Aset yang hanya
     * ada di cloud perangkat (mis. Google Photos) akan diunduh oleh
     * ContentResolver saat stream dibuka; selama penyalinan berjalan lama,
     * pemanggil menampilkan fase "Mengunduh dari cloud".
     */
    fun copyAssetToStaging(
        context: Context,
        localIdentifier: String,
        destination: File,
        onProgress: (Double, Boolean) -> Unit,
    ): PreparedSource? {
        val uri = assetUri(localIdentifier) ?: return null
        return try {
            destination.parentFile?.mkdirs()
            var copied = 0L
            val startedAt = System.currentTimeMillis()
            context.contentResolver.openInputStream(uri)?.buffered()?.use { input ->
                destination.outputStream().buffered().use { out ->
                    val buf = ByteArray(1024 * 1024)
                    var n: Int
                    while (input.read(buf).also { n = it } > 0) {
                        out.write(buf, 0, n)
                        copied += n
                        val elapsed = System.currentTimeMillis() - startedAt
                        // Bila penyalinan berjalan lebih dari 2 detik, kemungkinan
                        // aset sedang diunduh dari cloud: tampilkan fasenya.
                        onProgress(-1.0, elapsed > 2000)
                    }
                }
            } ?: return null
            if (copied == 0L && destination.length() == 0L) return null
            // Deteksi Motion Photo pada foto JPEG.
            var motionFile: File? = null
            if (!localIdentifier.startsWith("video:")) {
                val videoSize = MotionPhoto.pairedVideoSize(destination)
                if (videoSize != null && videoSize > 1024) {
                    val motionDest = File(destination.parentFile, destination.name + ".motion.mp4")
                    if (MotionPhoto.extractPairedVideo(destination, videoSize, motionDest)) {
                        motionFile = motionDest
                    }
                }
            }
            PreparedSource(destination, motionFile)
        } catch (_: Exception) { null }
    }
}

package com.adit.cloudvaultfork

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import java.security.MessageDigest
import java.text.DecimalFormat
import java.text.DecimalFormatSymbols
import java.util.Locale
import java.util.UUID

/** Tanggal serialisasi seperti Swift JSONEncoder bawaan: detik sejak epoch. */
object EpochSecondsSerializer : KSerializer<Long> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("EpochSeconds", PrimitiveKind.DOUBLE)
    override fun serialize(encoder: Encoder, value: Long) =
        encoder.encodeDouble(value / 1000.0)
    override fun deserialize(decoder: Decoder): Long =
        (decoder.decodeDouble() * 1000).toLong()
}

const val CHUNK_BYTES: Long = 19L * 1024 * 1024
const val MAX_DOWNLOAD_BYTES: Long = 20L * 1024 * 1024

enum class ItemKind { photo, video, file;
    val label: String get() = when (this) { photo -> "Foto"; video -> "Video"; file -> "File" }
}

enum class ItemStatus {
    waiting, uploading, done, failed, skipped, paused, cancelled;
    val label: String get() = when (this) {
        waiting -> "Menunggu"; uploading -> "Mengupload"; done -> "Terbackup"
        failed -> "Gagal"; skipped -> "Dilewati"; paused -> "Dijeda"; cancelled -> "Dibatalkan"
    }
}

@Serializable
data class VaultPart(
    val index: Int,
    val messageId: Int,
    val telegramFileId: String,
    val size: Long,
    val botId: String? = null,
    val botUsername: String? = null,
)

/** Komponen video pasangan Motion Photo / Live Photo. Satu item di galeri. */
@Serializable
data class LivePhotoComponent(
    val fileName: String,
    val fileSize: Long = 0,
    val sha256: String? = null,
    val parts: List<VaultPart>? = null,
    val telegramMessageId: Int? = null,
    val telegramFileId: String? = null,
    val botId: String? = null,
    val botUsername: String? = null,
    val downloadedName: String? = null,
)

@Serializable
data class MediaMetadata(
    val pixelWidth: Int? = null,
    val pixelHeight: Int? = null,
    val formatName: String? = null,
    val deviceMake: String? = null,
    val deviceModel: String? = null,
    val lensModel: String? = null,
    val focalLengthMM: Double? = null,
    val focalLength35MM: Double? = null,
    val aperture: Double? = null,
    val iso: Int? = null,
    val shutterSeconds: Double? = null,
    val exposureBiasEV: Double? = null,
    val flashFired: Boolean? = null,
    val orientation: Int? = null,
    val latitude: Double? = null,
    val longitude: Double? = null,
    val placeName: String? = null,
    val durationSeconds: Double? = null,
    val frameRate: Double? = null,
    val codecName: String? = null,
    val assetTraits: List<String>? = null,
    @Serializable(with = EpochSecondsSerializer::class)
    val captureDate: Long? = null,
) {
    val megapixels: Double?
        get() {
            val w = pixelWidth ?: return null; val h = pixelHeight ?: return null
            if (w <= 0 || h <= 0) return null
            return w.toDouble() * h / 1_000_000.0
        }
    val deviceName: String?
        get() {
            val parts = listOfNotNull(deviceMake?.trim(), deviceModel?.trim()).filter { it.isNotEmpty() }
            if (parts.isEmpty()) return null
            if (parts.size == 2 && parts[1].lowercase().startsWith(parts[0].lowercase())) return parts[1]
            return parts.joinToString(" ")
        }
    fun mergeMissing(other: MediaMetadata): MediaMetadata = copy(
        pixelWidth = pixelWidth ?: other.pixelWidth,
        pixelHeight = pixelHeight ?: other.pixelHeight,
        formatName = formatName ?: other.formatName,
        deviceMake = deviceMake ?: other.deviceMake,
        deviceModel = deviceModel ?: other.deviceModel,
        lensModel = lensModel ?: other.lensModel,
        focalLengthMM = focalLengthMM ?: other.focalLengthMM,
        focalLength35MM = focalLength35MM ?: other.focalLength35MM,
        aperture = aperture ?: other.aperture,
        iso = iso ?: other.iso,
        shutterSeconds = shutterSeconds ?: other.shutterSeconds,
        exposureBiasEV = exposureBiasEV ?: other.exposureBiasEV,
        flashFired = flashFired ?: other.flashFired,
        orientation = orientation ?: other.orientation,
        latitude = latitude ?: other.latitude,
        longitude = longitude ?: other.longitude,
        placeName = placeName ?: other.placeName,
        durationSeconds = durationSeconds ?: other.durationSeconds,
        frameRate = frameRate ?: other.frameRate,
        codecName = codecName ?: other.codecName,
        assetTraits = assetTraits ?: other.assetTraits,
        captureDate = captureDate ?: other.captureDate,
    )
}

@Serializable
data class VaultItem(
    val id: String = UUID.randomUUID().toString(),
    val localIdentifier: String? = null,
    val fileName: String,
    val kind: ItemKind,
    val status: ItemStatus = ItemStatus.waiting,
    @Serializable(with = EpochSecondsSerializer::class)
    val createdAt: Long = System.currentTimeMillis(),
    @Serializable(with = EpochSecondsSerializer::class)
    val addedAt: Long = System.currentTimeMillis(),
    val fileSize: Long = 0,
    val telegramMessageId: Int? = null,
    val telegramFileId: String? = null,
    val thumbnailFileId: String? = null,
    val duration: Double? = null,
    val errorMessage: String? = null,
    val retryCount: Int = 0,
    val source: String = "manual",
    val thumbnailName: String? = null,
    val downloadedName: String? = null,
    val parts: List<VaultPart>? = null,
    val sha256: String? = null,
    val metadata: MediaMetadata? = null,
    val folderId: String? = null,
    val isStarred: Boolean? = null,
    val origin: String? = null,
    val botId: String? = null,
    val botUsername: String? = null,
    val livePhoto: LivePhotoComponent? = null,
) {
    val isLivePhoto: Boolean get() = livePhoto != null
    val primaryFileSize: Long
        get() {
            val lp = livePhoto
            return if (lp != null && lp.fileSize > 0 && fileSize > lp.fileSize) fileSize - lp.fileSize else fileSize
        }
    val effectiveOrigin: String
        get() {
            if (origin == "gallery" || origin == "files") return origin!!
            return if (folderId != null || source == "file") "files" else "gallery"
        }
    val isGalleryOrigin: Boolean get() = effectiveOrigin == "gallery"
    val isFilesOrigin: Boolean get() = effectiveOrigin == "files"
    val originLabel: String get() = if (isFilesOrigin) "File" else "Galeri"
    val partCount: Int get() = (parts?.size ?: 0) + (livePhoto?.parts?.size ?: 0)
    val isLegacyOversize: Boolean get() = partCount == 0 && fileSize > MAX_DOWNLOAD_BYTES && status == ItemStatus.done
    val category: String
        get() {
            val ext = fileName.substringAfterLast('.', "").lowercase()
            return when (kind) {
                ItemKind.photo -> "Images"
                ItemKind.video -> "Videos"
                ItemKind.file -> when {
                    ext in listOf("mp3", "m4a", "wav", "ogg", "flac") -> "Audio"
                    ext == "pdf" -> "PDFs"
                    ext in listOf("zip", "rar", "7z", "tar", "gz") -> "Archives"
                    else -> "Documents"
                }
            }
        }
}

@Serializable
data class BotAccount(
    val id: String,
    val username: String,
    val isPrimary: Boolean,
)

@Serializable
data class VaultFolder(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val parentId: String? = null,
    @Serializable(with = EpochSecondsSerializer::class)
    val createdAt: Long = System.currentTimeMillis(),
)

@Serializable
data class IndexExport(
    val version: Int = 1,
    @Serializable(with = EpochSecondsSerializer::class)
    val exportedAt: Long = System.currentTimeMillis(),
    val channelTitle: String? = null,
    val items: List<VaultItem> = emptyList(),
    val folders: List<VaultFolder> = emptyList(),
)

enum class TransferDirection { upload, download;
    val label: String get() = if (this == upload) "Upload" else "Unduh"
}

enum class TransferPhase {
    waiting, preparing, downloadingFromCloud, uploading, waitingResponse,
    downloadingFromTelegram, merging, verifying, paused, waitingRateLimit,
    failed, completed, cancelled;
    val label: String get() = when (this) {
        waiting -> "Menunggu"; preparing -> "Menyiapkan"
        downloadingFromCloud -> "Mengunduh dari cloud"; uploading -> "Mengupload"
        waitingResponse -> "Menunggu Telegram"
        downloadingFromTelegram -> "Mengunduh"; merging -> "Menggabungkan"
        verifying -> "Memverifikasi"; paused -> "Dijeda"
        waitingRateLimit -> "Menunggu batas"; failed -> "Gagal"
        completed -> "Selesai"; cancelled -> "Dibatalkan"
    }
    val isActive: Boolean get() = this in listOf(
        preparing, downloadingFromCloud, uploading, waitingResponse,
        downloadingFromTelegram, merging, verifying, waitingRateLimit
    )
    val isQueued: Boolean get() = this == waiting || this == paused
}

data class TransferState(
    val itemId: String,
    val direction: TransferDirection,
    val phase: TransferPhase,
    val fraction: Double = 0.0,
    val transferredBytes: Long = 0,
    val totalBytes: Long = 0,
    val bytesPerSecond: Double? = null,
    val etaSeconds: Double? = null,
    val detail: String? = null,
    val errorMessage: String? = null,
    val partIndex: Int? = null,
    val partCount: Int? = null,
    val retryInSeconds: Int? = null,
    val updatedAt: Long = System.currentTimeMillis(),
) {
    val percentText: String get() = "${(fraction.coerceIn(0.0, 1.0) * 100).toInt()}%"
}

sealed class VaultException(message: String) : Exception(message) {
    class Message(msg: String) : VaultException(msg)
    class RateLimited(val retryAfter: Int) : VaultException("Batas Telegram tercapai, coba lagi dalam $retryAfter detik.")
    class Stalled(msg: String) : VaultException(msg)
    val isRetryableStall: Boolean get() = this is Stalled
}

fun formatBytes(bytes: Long): String {
    val units = listOf("B", "KB", "MB", "GB", "TB")
    var value = bytes.coerceAtLeast(0).toDouble()
    var unit = 0
    while (value >= 1000 && unit < units.size - 1) { value /= 1000; unit++ }
    if (unit == 0) return "$bytes B"
    val fmt = DecimalFormat(if (value < 100) "#.#" else "#", DecimalFormatSymbols(Locale("id", "ID")))
    return "${fmt.format(value)} ${units[unit]}"
}

fun formatDuration(seconds: Double): String {
    val total = seconds.toInt()
    return if (total >= 3600) "%d:%02d:%02d".format(total / 3600, (total % 3600) / 60, total % 60)
    else "%d:%02d".format(total / 60, total % 60)
}

fun sha256Hex(file: java.io.File): String? {
    return try {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().buffered().use { input ->
            val buf = ByteArray(1024 * 1024)
            var n: Int
            while (input.read(buf).also { n = it } > 0) digest.update(buf, 0, n)
        }
        digest.digest().joinToString("") { "%02x".format(it) }
    } catch (_: Exception) { null }
}

fun sanitizeSecrets(text: String, tokens: List<String>): String {
    var result = text
    for (token in tokens) {
        if (token.isNotEmpty()) result = result.replace(token, "[token disembunyikan]")
    }
    result = result.replace(Regex("bot[0-9]{5,}:[A-Za-z0-9_-]{20,}"), "bot[token disembunyikan]")
    result = result.replace(Regex("[0-9]{5,}:[A-Za-z0-9_-]{30,}"), "[token disembunyikan]")
    return result
}

fun safeErrorText(error: Throwable, tokens: List<String>): String =
    sanitizeSecrets(error.message ?: error.toString(), tokens)

fun mimeTypeFor(fileName: String): String {
    return when (fileName.substringAfterLast('.', "").lowercase()) {
        "jpg", "jpeg" -> "image/jpeg"
        "png" -> "image/png"
        "heic", "heif" -> "image/heif"
        "gif" -> "image/gif"
        "webp" -> "image/webp"
        "mp4", "m4v" -> "video/mp4"
        "mov" -> "video/quicktime"
        "mp3" -> "audio/mpeg"
        "m4a" -> "audio/mp4"
        "wav" -> "audio/wav"
        "pdf" -> "application/pdf"
        "zip" -> "application/zip"
        else -> "application/octet-stream"
    }
}

fun kindForFile(fileName: String, isVideo: Boolean = false): ItemKind {
    val ext = fileName.substringAfterLast('.', "").lowercase()
    return when {
        isVideo || ext in listOf("mp4", "mov", "m4v", "mkv", "webm", "3gp") -> ItemKind.video
        ext in listOf("jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "bmp", "dng", "tif", "tiff") -> ItemKind.photo
        else -> ItemKind.file
    }
}

fun formatNameFor(fileName: String): String? = when (fileName.substringAfterLast('.', "").lowercase()) {
    "heic", "heif" -> "HEIF"; "jpg", "jpeg" -> "JPEG"; "png" -> "PNG"; "gif" -> "GIF"
    "webp" -> "WebP"; "dng" -> "DNG"; "tif", "tiff" -> "TIFF"; "mov" -> "MOV"
    "mp4", "m4v" -> "MP4"; "mp3" -> "MP3"; "m4a" -> "M4A"; "pdf" -> "PDF"; "zip" -> "ZIP"
    else -> null
}

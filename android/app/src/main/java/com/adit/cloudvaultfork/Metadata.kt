package com.adit.cloudvaultfork

import android.content.Context
import android.location.Geocoder
import android.media.MediaMetadataRetriever
import androidx.exifinterface.media.ExifInterface
import java.io.File
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone

object MetadataExtractor {

    fun formatName(fileName: String): String? = formatNameFor(fileName)

    fun saneCaptureDate(millis: Long?): Long? {
        if (millis == null) return null
        val year1990 = 631152000000L
        if (millis < year1990) return null
        if (millis > System.currentTimeMillis() + 48L * 3600 * 1000) return null
        return millis
    }

    private fun parseExifDate(text: String?, offset: String?): Long? {
        if (text.isNullOrBlank()) return null
        return try {
            val parser = SimpleDateFormat("yyyy:MM:dd HH:mm:ss", Locale.US)
            parser.timeZone = parseOffset(offset) ?: TimeZone.getDefault()
            parser.parse(text)?.time?.let { saneCaptureDate(it) }
        } catch (_: Exception) { null }
    }

    private fun parseOffset(offset: String?): TimeZone? {
        if (offset.isNullOrBlank()) return null
        return try {
            val clean = offset.trim()
            val sign = if (clean.startsWith("-")) -1 else 1
            val parts = clean.removePrefix("+").removePrefix("-").split(":")
            val hours = parts.getOrNull(0)?.toIntOrNull() ?: return null
            val minutes = parts.getOrNull(1)?.toIntOrNull() ?: 0
            val millis = sign * (hours * 3600 + minutes * 60) * 1000
            SimpleTimeZoneShim(millis)
        } catch (_: Exception) { null }
    }

    private fun SimpleTimeZoneShim(millis: Int): TimeZone {
        return object : java.util.SimpleTimeZone(millis, "EXIF") {}
    }

    fun extract(file: File, kind: ItemKind): MediaMetadata {
        var meta = MediaMetadata(formatName = formatName(file.name))
        try {
            when (kind) {
                ItemKind.photo -> {
                    val exif = ExifInterface(file.absolutePath)
                    meta = meta.copy(
                        pixelWidth = exif.getAttributeInt(ExifInterface.TAG_IMAGE_WIDTH, 0).takeIf { it > 0 }
                            ?: exif.getAttributeInt(ExifInterface.TAG_PIXEL_X_DIMENSION, 0).takeIf { it > 0 },
                        pixelHeight = exif.getAttributeInt(ExifInterface.TAG_IMAGE_LENGTH, 0).takeIf { it > 0 }
                            ?: exif.getAttributeInt(ExifInterface.TAG_PIXEL_Y_DIMENSION, 0).takeIf { it > 0 },
                        deviceMake = exif.getAttribute(ExifInterface.TAG_MAKE),
                        deviceModel = exif.getAttribute(ExifInterface.TAG_MODEL),
                        lensModel = exif.getAttribute(ExifInterface.TAG_LENS_MODEL),
                        focalLengthMM = parseRational(exif.getAttribute(ExifInterface.TAG_FOCAL_LENGTH)),
                        focalLength35MM = exif.getAttributeInt(ExifInterface.TAG_FOCAL_LENGTH_IN_35MM_FILM, 0).takeIf { it > 0 }?.toDouble(),
                        aperture = parseRational(exif.getAttribute(ExifInterface.TAG_F_NUMBER)),
                        iso = exif.getAttributeInt(ExifInterface.TAG_PHOTOGRAPHIC_SENSITIVITY, 0).takeIf { it > 0 }
                            ?: exif.getAttributeInt(ExifInterface.TAG_ISO_SPEED_RATINGS, 0).takeIf { it > 0 },
                        shutterSeconds = parseRational(exif.getAttribute(ExifInterface.TAG_EXPOSURE_TIME)),
                        exposureBiasEV = parseRational(exif.getAttribute(ExifInterface.TAG_EXPOSURE_BIAS_VALUE)),
                        flashFired = exif.getAttributeInt(ExifInterface.TAG_FLASH, -1).takeIf { it >= 0 }?.let { it and 1 == 1 },
                        orientation = exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, 0).takeIf { it > 0 },
                        captureDate = parseExifDate(
                            exif.getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL)
                                ?: exif.getAttribute(ExifInterface.TAG_DATETIME_DIGITIZED)
                                ?: exif.getAttribute(ExifInterface.TAG_DATETIME),
                            exif.getAttribute(ExifInterface.TAG_OFFSET_TIME_ORIGINAL)
                                ?: exif.getAttribute(ExifInterface.TAG_OFFSET_TIME_DIGITIZED),
                        ),
                    )
                    val latLong = FloatArray(2)
                    if (exif.getLatLong(latLong)) {
                        meta = meta.copy(latitude = latLong[0].toDouble(), longitude = latLong[1].toDouble())
                    }
                }
                ItemKind.video -> {
                    val retriever = MediaMetadataRetriever()
                    try {
                        retriever.setDataSource(file.absolutePath)
                        val width = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull()
                        val height = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull()
                        val durationMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
                        val fps = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_CAPTURE_FRAMERATE)?.toDoubleOrNull()
                        val date = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DATE)
                        val location = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_LOCATION)
                        var lat: Double? = null; var lon: Double? = null
                        if (location != null) {
                            // Format ISO 6709: +lat+lon/ atau -lat-lon/
                            val m = Regex("([+-]\\d+\\.\\d+)([+-]\\d+\\.\\d+)").find(location)
                            if (m != null) { lat = m.groupValues[1].toDoubleOrNull(); lon = m.groupValues[2].toDoubleOrNull() }
                        }
                        meta = meta.copy(
                            pixelWidth = width, pixelHeight = height,
                            durationSeconds = durationMs?.let { it / 1000.0 },
                            frameRate = fps,
                            latitude = lat, longitude = lon,
                            captureDate = date?.let { parseVideoDate(it) },
                        )
                    } finally {
                        try { retriever.release() } catch (_: Exception) { }
                    }
                }
                ItemKind.file -> { }
            }
        } catch (_: Exception) { }
        return meta
    }

    private fun parseVideoDate(text: String): Long? {
        // MediaMetadataRetriever memberi tanggal ISO 8601.
        return try {
            val parser = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", Locale.US)
            parser.timeZone = TimeZone.getTimeZone("UTC")
            parser.parse(text.replace("Z", "").substringBefore("+"))?.time?.let { saneCaptureDate(it) }
        } catch (_: Exception) { null }
    }

    private fun parseRational(text: String?): Double? {
        if (text.isNullOrBlank()) return null
        return try {
            if (text.contains("/")) {
                val parts = text.split("/")
                if (parts.size != 2) return null
                val n = parts[0].toDouble()
                val d = parts[1].toDouble()
                if (d == 0.0) null else n / d
            } else text.toDouble()
        } catch (_: Exception) { null }
    }

    fun fillPlaceName(context: Context, meta: MediaMetadata): MediaMetadata {
        val lat = meta.latitude ?: return meta
        val lon = meta.longitude ?: return meta
        if (meta.placeName != null) return meta
        return try {
            if (!Geocoder.isPresent()) return meta
            val geocoder = Geocoder(context, Locale("id", "ID"))
            @Suppress("DEPRECATION")
            val addresses = geocoder.getFromLocation(lat, lon, 1)
            val address = addresses?.firstOrNull() ?: return meta
            val name = listOfNotNull(address.locality, address.subAdminArea, address.adminArea, address.countryName)
                .firstOrNull { !it.isNullOrBlank() }
            meta.copy(placeName = name)
        } catch (_: Exception) { meta }
    }
}

/**
 * Deteksi Motion Photo Android: JPEG berisi segmen XMP dengan penanda
 * GCamera:MotionPhoto dan offset microvideo di akhir file.
 * Mengembalikan ukuran video pasangan (byte dari akhir file) bila ada.
 */
object MotionPhoto {
    fun pairedVideoSize(file: File): Long? {
        return try {
            if (file.length() < 64) return null
            val head = ByteArray(65536)
            var readHead = 0
            file.inputStream().buffered().use { input ->
                while (readHead < head.size) {
                    val n = input.read(head, readHead, head.size - readHead)
                    if (n <= 0) break
                    readHead += n
                }
            }
            val headText = String(head, 0, readHead, Charsets.ISO_8859_1)
            if (!headText.contains("MotionPhoto") && !headText.contains("GCamera")) return null
            // Offset microvideo ada di XMP: "MicroVideoOffset" atau di trailer.
            val tailSize = 4096
            val tail = ByteArray(tailSize)
            java.io.RandomAccessFile(file, "r").use { raf ->
                val start = maxOf(0L, file.length() - tailSize)
                raf.seek(start)
                val n = raf.read(tail)
                val tailText = String(tail, 0, maxOf(0, n), Charsets.ISO_8859_1)
                val m = Regex("MicroVideoOffset[^0-9]*([0-9]+)").find(headText + tailText)
                    ?: Regex("Item:MicroVideoOffset[^0-9]*([0-9]+)").find(headText)
                val offset = m?.groupValues?.get(1)?.toLongOrNull()
                if (offset != null && offset > 0 && offset < file.length()) return file.length() - offset
                // Fallback: cari penanda ftyp/mp4 di 16 KB terakhir.
                val scan = 16384
                val buf = ByteArray(scan)
                raf.seek(maxOf(0L, file.length() - scan))
                val read = raf.read(buf)
                if (read > 0) {
                    val text = String(buf, 0, read, Charsets.ISO_8859_1)
                    val idx = text.lastIndexOf("ftyp")
                    if (idx >= 4) {
                        val size = file.length() - (file.length() - scan + idx - 4)
                        if (size > 1024) return size
                    }
                }
            }
            null
        } catch (_: Exception) { null }
    }

    /** Pisahkan video pasangan ke [destination], kembalikan true bila berhasil. */
    fun extractPairedVideo(file: File, videoSize: Long, destination: File): Boolean {
        return try {
            destination.parentFile?.mkdirs()
            java.io.RandomAccessFile(file, "r").use { raf ->
                raf.seek(file.length() - videoSize)
                destination.outputStream().buffered().use { out ->
                    val buf = ByteArray(1024 * 1024)
                    var remaining = videoSize
                    while (remaining > 0) {
                        val want = minOf(buf.size.toLong(), remaining).toInt()
                        val n = raf.read(buf, 0, want)
                        if (n <= 0) break
                        out.write(buf, 0, n)
                        remaining -= n
                    }
                    remaining == 0L
                }
            }
        } catch (_: Exception) { false }
    }
}

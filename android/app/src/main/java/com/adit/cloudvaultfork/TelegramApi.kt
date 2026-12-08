package com.adit.cloudvaultfork

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.asRequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okio.BufferedSink
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.math.max

@Serializable
data class TgUser(val id: Long, val first_name: String? = null, val username: String? = null)

@Serializable
data class TgChat(val id: Long, val title: String? = null, val type: String? = null, val username: String? = null)

@Serializable
data class TgThumbnail(val file_id: String)

@Serializable
data class TgFileInfo(
    val file_id: String,
    val file_size: Long? = null,
    val thumbnail: TgThumbnail? = null,
)

@Serializable
data class TgMessage(
    val message_id: Int,
    val document: TgFileInfo? = null,
    val video: TgFileInfo? = null,
    val photo: List<TgFileInfo>? = null,
) {
    val bestFileId: String? get() = document?.file_id ?: video?.file_id ?: photo?.lastOrNull()?.file_id
    val bestThumbnailFileId: String? get() = document?.thumbnail?.file_id ?: video?.thumbnail?.file_id
}

@Serializable
data class TgFilePath(val file_path: String? = null)

@Serializable
data class TgParameters(val retry_after: Int? = null)

@Serializable
data class TgResponse<T>(
    val ok: Boolean,
    val result: T? = null,
    val description: String? = null,
    val error_code: Int? = null,
    val parameters: TgParameters? = null,
)

@Serializable
data class TgChatMember(val status: String)

val tgJson = Json { ignoreUnknownKeys = true; explicitNulls = false }

/**
 * Satu sesi OkHttp bersama untuk semua transfer, dengan watchdog kemacetan
 * di lapisan pemanggil: byte berhenti 45 detik, atau 100% terkirim tanpa
 * respons 30 detik, dibatalkan dan dicoba lagi.
 */
class TelegramApi(private val token: String, private val tokensForSanitize: () -> List<String>) {
    private val client: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(30, TimeUnit.SECONDS)
        .readTimeout(60, TimeUnit.SECONDS)
        .writeTimeout(60, TimeUnit.SECONDS)
        .callTimeout(1200, TimeUnit.SECONDS)
        .build()

    private fun url(method: String) = "https://api.telegram.org/bot$token/$method"

    private fun sanitize(text: String): String = sanitizeSecrets(text, tokensForSanitize())

    private fun postJson(method: String, jsonBody: String): String {
        val request = Request.Builder()
            .url(url(method))
            .post(jsonBody.toRequestBody("application/json".toMediaType()))
            .build()
        client.newCall(request).execute().use { response ->
            val body = response.body?.string() ?: ""
            if (response.code == 429) {
                val parsed = runCatching {
                    tgJson.decodeFromString<TgResponse<Unit>>(body)
                }.getOrNull()
                throw VaultException.RateLimited(max(1, parsed?.parameters?.retry_after ?: 5))
            }
            if (!response.isSuccessful) {
                throw VaultException.Message(sanitize("Telegram menolak permintaan ($method, HTTP ${response.code})."))
            }
            return body
        }
    }

    fun getMe(): TgUser {
        val body = postJson("getMe", "{}")
        val decoded = tgJson.decodeFromString<TgResponse<TgUser>>(body)
        if (!decoded.ok || decoded.result == null) throw VaultException.Message(sanitize(decoded.description ?: "Telegram menolak getMe."))
        return decoded.result
    }

    fun getChat(chatId: String): TgChat {
        val body = postJson("getChat", """{"chat_id":"$chatId"}""")
        val decoded = tgJson.decodeFromString<TgResponse<TgChat>>(body)
        if (!decoded.ok || decoded.result == null) throw VaultException.Message(sanitize(decoded.description ?: "Channel tidak ditemukan."))
        return decoded.result
    }

    fun getChatMember(chatId: String, userId: Long): TgChatMember {
        val body = postJson("getChatMember", """{"chat_id":"$chatId","user_id":$userId}""")
        val decoded = tgJson.decodeFromString<TgResponse<TgChatMember>>(body)
        if (!decoded.ok || decoded.result == null) throw VaultException.Message(sanitize(decoded.description ?: "Tidak bisa memeriksa admin channel."))
        return decoded.result
    }

    fun deleteMessage(chatId: String, messageId: Int) {
        val body = postJson("deleteMessage", """{"chat_id":"$chatId","message_id":$messageId}""")
        val decoded = tgJson.decodeFromString<TgResponse<Boolean>>(body)
        if (!decoded.ok) throw VaultException.Message(sanitize(decoded.description ?: "Gagal menghapus pesan."))
    }

    /**
     * Upload satu potongan dari file sumber, dibaca streaming per 1 MB.
     * [onProgress] menerima (terkirim, total). [progressTracker] mencatat
     * waktu kemajuan terakhir untuk watchdog pemanggil.
     */
    fun sendDocument(
        sourceFile: File,
        offset: Long,
        length: Long,
        fileName: String,
        chatId: String,
        caption: String,
        onProgress: (Long, Long) -> Unit,
        tracker: ProgressTracker,
    ): TgMessage {
        val safeName = fileName.replace("\"", "_")
        val boundary = "CloudVaultFork-${java.util.UUID.randomUUID()}"
        val header = StringBuilder()
        header.append("--$boundary\r\n")
        header.append("Content-Disposition: form-data; name=\"chat_id\"\r\n\r\n")
        header.append("$chatId\r\n")
        header.append("--$boundary\r\n")
        header.append("Content-Disposition: form-data; name=\"caption\"\r\n\r\n")
        header.append("$caption\r\n")
        header.append("--$boundary\r\n")
        header.append("Content-Disposition: form-data; name=\"document\"; filename=\"$safeName\"\r\n")
        header.append("Content-Type: application/octet-stream\r\n\r\n")
        val footer = "\r\n--$boundary--\r\n".toByteArray(Charsets.UTF_8)
        val headerBytes = header.toString().toByteArray(Charsets.UTF_8)
        val total = headerBytes.size + length + footer.size

        val body = object : RequestBody() {
            override fun contentType() = "multipart/form-data; boundary=$boundary".toMediaType()
            override fun contentLength(): Long = total
            override fun writeTo(sink: BufferedSink) {
                sink.write(headerBytes)
                var remaining = length
                var sent: Long = 0
                FileInputStream(sourceFile).use { input ->
                    input.channel.position(offset)
                    val buf = ByteArray(1024 * 1024)
                    while (remaining > 0) {
                        val want = minOf(buf.size.toLong(), remaining).toInt()
                        val read = input.read(buf, 0, want)
                        if (read <= 0) break
                        sink.write(buf, 0, read)
                        sent += read
                        remaining -= read
                        tracker.record(sent, total)
                        onProgress(sent, total)
                        sink.flush()
                    }
                }
                if (sent != length) throw IOException("File sumber berubah saat dibaca.")
                sink.write(footer)
            }
        }
        val request = Request.Builder()
            .url(url("sendDocument"))
            .post(body)
            .build()
        val call = client.newCall(request)
        tracker.bind { call.cancel() }
        try {
            call.execute().use { response ->
                val bodyText = response.body?.string() ?: ""
                if (response.code == 429) {
                    val parsed = runCatching {
                        tgJson.decodeFromString<TgResponse<Unit>>(bodyText)
                    }.getOrNull()
                    throw VaultException.RateLimited(max(1, parsed?.parameters?.retry_after ?: 5))
                }
                if (!response.isSuccessful) throw VaultException.Message(sanitize("Upload ditolak Telegram (HTTP ${response.code})."))
                val decoded = tgJson.decodeFromString<TgResponse<TgMessage>>(bodyText)
                if (!decoded.ok || decoded.result == null) {
                    decoded.rateLimitError()?.let { throw it }
                    throw VaultException.Message(sanitize(decoded.description ?: "Upload ditolak Telegram."))
                }
                return decoded.result
            }
        } catch (e: IOException) {
            if (tracker.stalled) throw VaultException.Stalled("Transfer macet, dicoba lagi.")
            throw e
        } finally {
            tracker.unbind()
        }
    }

    private fun TgResponse<*>.rateLimitError(): VaultException? {
        if (error_code != 429) return null
        return VaultException.RateLimited(max(1, parameters?.retry_after ?: 5))
    }

    fun downloadFile(fileId: String, destination: File, onProgress: (Long, Long) -> Unit, tracker: ProgressTracker) {
        val infoBody = postJson("getFile", """{"file_id":"$fileId"}""")
        val info = tgJson.decodeFromString<TgResponse<TgFilePath>>(infoBody)
        val path = info.result?.file_path ?: throw VaultException.Message("Telegram tidak memberi jalur file untuk diunduh.")
        val request = Request.Builder()
            .url("https://api.telegram.org/file/bot$token/$path")
            .build()
        val call = client.newCall(request)
        tracker.bind { call.cancel() }
        try {
            call.execute().use { response ->
                if (!response.isSuccessful) throw VaultException.Message("Unduhan gagal (HTTP ${response.code}).")
                val total = response.body?.contentLength() ?: -1L
                var received: Long = 0
                destination.parentFile?.mkdirs()
                val tmp = File(destination.parentFile, destination.name + ".tmp")
                tmp.outputStream().buffered().use { out ->
                    val source = response.body!!.byteStream()
                    val buf = ByteArray(1024 * 1024)
                    var n: Int
                    while (source.read(buf).also { n = it } > 0) {
                        out.write(buf, 0, n)
                        received += n
                        tracker.record(received, total)
                        onProgress(received, total)
                    }
                }
                if (tmp.exists()) tmp.renameTo(destination)
            }
        } catch (e: IOException) {
            if (tracker.stalled) throw VaultException.Stalled("Unduhan macet, dicoba lagi.")
            throw e
        } finally {
            tracker.unbind()
        }
    }
}

/** Mencatat kemajuan byte dan pemicu pembatalan untuk watchdog. */
class ProgressTracker {
    @Volatile var lastProgressAt: Long = System.currentTimeMillis()
    @Volatile var startedAt: Long = System.currentTimeMillis()
    @Volatile var sentBytes: Long = 0
    @Volatile var expectedBytes: Long = 0
    @Volatile var fullAt: Long? = null
    @Volatile var stalled: Boolean = false
    @Volatile private var cancelAction: (() -> Unit)? = null

    fun record(sent: Long, expected: Long) {
        if (sent > sentBytes) { sentBytes = sent; lastProgressAt = System.currentTimeMillis() }
        if (expected > 0) expectedBytes = expected
        if (expectedBytes > 0 && sentBytes >= expectedBytes && fullAt == null) fullAt = System.currentTimeMillis()
    }

    fun bind(action: () -> Unit) { cancelAction = action }
    fun unbind() { cancelAction = null }
    fun cancel() { cancelAction?.invoke() }

    /** True bila byte berhenti 45 detik, atau 100% tanpa respons 30 detik. */
    fun checkStall(now: Long = System.currentTimeMillis()): Boolean {
        val full = fullAt
        val (limit, since) = if (full != null) 30_000L to full else 45_000L to maxOf(startedAt, lastProgressAt)
        if (now - since > limit) { stalled = true; cancel(); return true }
        return false
    }
}

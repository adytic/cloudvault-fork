package com.adit.cloudvaultfork

import android.content.Context
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.util.Locale
import kotlin.math.max
import kotlin.random.Random

/** Gerbang pacing per bot: awal pengiriman berjarak minimal interval adaptif. */
class BotGate {
    private val mutex = Mutex()
    private val lastStart = mutableMapOf<String, Long>()
    private val intervals = mutableMapOf<String, Long>()
    private val restUntil = mutableMapOf<String, Long>()

    suspend fun acquire(botId: String) {
        while (true) {
            val waitMs = mutex.withLock {
                val now = System.currentTimeMillis()
                val rest = restUntil[botId] ?: 0L
                if (now < rest) return@withLock rest - now
                val interval = intervals.getOrDefault(botId, 1100L)
                val last = lastStart[botId] ?: 0L
                val wait = interval - (now - last)
                if (wait > 0) return@withLock wait
                lastStart[botId] = now
                0L
            }
            if (waitMs <= 0L) return
            delay(waitMs)
        }
    }

    fun onRateLimited(botId: String, retryAfterSeconds: Int) {
        val jitter = Random.nextLong(0, 3000)
        restUntil[botId] = System.currentTimeMillis() + retryAfterSeconds * 1000L + jitter
        intervals[botId] = minOf(3000L, intervals.getOrDefault(botId, 1100L) + 500L)
    }

    fun onSuccess(botId: String) {
        val current = intervals.getOrDefault(botId, 1100L)
        if (current > 1100L) intervals[botId] = max(1100L, current - 100L)
    }

    fun isResting(botId: String): Boolean =
        (restUntil[botId] ?: 0L) > System.currentTimeMillis()
}

private data class SpeedSample(val timeMs: Long, val bytes: Long)

class SpeedTracker {
    private val samples = ArrayDeque<SpeedSample>()
    private var lastTimeMs = 0L
    fun reset() { samples.clear(); lastTimeMs = 0L }
    fun add(bytes: Long) {
        val now = System.currentTimeMillis()
        if (now - lastTimeMs < 200) return
        lastTimeMs = now
        samples.addLast(SpeedSample(now, bytes))
        while (samples.size > 2 && now - samples.first().timeMs > 5000) samples.removeFirst()
    }
    fun bytesPerSecond(): Double? {
        if (samples.size < 2) return null
        val first = samples.first(); val last = samples.last()
        val dt = (last.timeMs - first.timeMs) / 1000.0
        if (dt <= 0) return null
        val speed = (last.bytes - first.bytes) / dt
        return if (speed > 0) speed else null
    }
}

/**
 * Mesin transfer terpusat: upload dan download berbagi model fase yang sama.
 * Paralel maksimal 3 transfer, pacing per bot, watchdog kemacetan, dan
 * retry otomatis untuk kemacetan/putus jaringan sesaat.
 */
class TransferEngine(private val store: VaultStore) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val gate = BotGate()
    private val uploadSemaphore = Semaphore(3)
    private val downloadSemaphore = Semaphore(3)
    private val itemJobs = mutableMapOf<String, Job>()
    private val downloadJobs = mutableMapOf<String, Job>()
    private val jobsMutex = Mutex()

    private val _uploadStates = MutableStateFlow<Map<String, TransferState>>(emptyMap())
    val uploadStates: StateFlow<Map<String, TransferState>> = _uploadStates.asStateFlow()
    private val _downloadStates = MutableStateFlow<Map<String, TransferState>>(emptyMap())
    val downloadStates: StateFlow<Map<String, TransferState>> = _downloadStates.asStateFlow()

    private var botRoundRobin = 0

    /** Rotasi antar bot, lewati bot yang sedang istirahat karena 429. */
    private fun pickBot(): BotAccount? {
        val bots = store.bots.value
        if (bots.isEmpty()) return null
        repeat(bots.size) {
            botRoundRobin = (botRoundRobin + 1) % bots.size
            val candidate = bots[botRoundRobin]
            if (!gate.isResting(candidate.id)) return candidate
        }
        return bots[botRoundRobin]
    }

    private fun setUploadState(state: TransferState) {
        _uploadStates.update { it + (state.itemId to state) }
    }

    private fun setDownloadState(state: TransferState) {
        _downloadStates.update { it + (state.itemId to state) }
    }

    fun uploadStateFor(item: VaultItem): TransferState {
        val existing = _uploadStates.value[item.id]
        if (existing != null) return existing
        val phase = when (item.status) {
            ItemStatus.waiting -> TransferPhase.waiting
            ItemStatus.uploading -> TransferPhase.uploading
            ItemStatus.paused -> TransferPhase.paused
            ItemStatus.failed -> TransferPhase.failed
            ItemStatus.done -> TransferPhase.completed
            else -> TransferPhase.waiting
        }
        return TransferState(item.id, TransferDirection.upload, phase, totalBytes = item.fileSize)
    }

    fun downloadStateFor(item: VaultItem): TransferState? = _downloadStates.value[item.id]

    fun seedStates(items: List<VaultItem>) {
        val seeds = items.filter { it.status in listOf(ItemStatus.waiting, ItemStatus.uploading, ItemStatus.paused, ItemStatus.failed) }
            .associate { it.id to uploadStateFor(it) }
        _uploadStates.update { current -> current + seeds }
    }

    // MARK: Antrean upload

    fun processQueue() {
        scope.launch {
            if (store.uploadPaused.value) return@launch
            val waiting = store.items.value.filter {
                it.status == ItemStatus.waiting && !store.isItemPaused(it.id) && !store.isCancelRequested(it.id)
            }.sortedBy { it.addedAt }
            for (item in waiting) {
                jobsMutex.withLock {
                    if (itemJobs.containsKey(item.id)) return@withLock
                    if (store.activeUploadCount() >= 3) return@withLock
                    itemJobs[item.id] = scope.launch { runUpload(item) }
                }
            }
        }
    }

    private suspend fun runUpload(initial: VaultItem) {
        var item = store.getItem(initial.id) ?: return
        try {
            uploadItem(item)
        } catch (e: kotlinx.coroutines.CancellationException) {
            // Batal oleh user: status ditangani cancelItem.
            throw e
        } catch (e: Exception) {
            val current = store.getItem(item.id)
            if (current != null && current.status == ItemStatus.uploading) {
                val message = safeErrorText(e, store.allTokens())
                store.updateItem(current.copy(status = ItemStatus.failed, errorMessage = message))
                setUploadState(TransferState(item.id, TransferDirection.upload, TransferPhase.failed, errorMessage = message, totalBytes = item.fileSize))
            }
        } finally {
            jobsMutex.withLock { itemJobs.remove(item.id) }
            processQueue()
        }
    }

    private suspend fun uploadItem(item: VaultItem) {
        val context = store.context
        var current = store.getItem(item.id) ?: return
        if (store.uploadPaused.value || store.isItemPaused(item.id)) {
            setUploadState(TransferState(item.id, TransferDirection.upload, TransferPhase.paused, totalBytes = item.fileSize))
            return
        }
        setUploadState(TransferState(item.id, TransferDirection.upload, TransferPhase.preparing, totalBytes = item.fileSize))
        store.updateItem(current.copy(status = ItemStatus.uploading, errorMessage = null))

        // 1. Siapkan file sumber (ekspor galeri / staging file).
        val prepared = withContext(Dispatchers.IO) {
            store.resolveSourceFile(current) { fraction, isCloud ->
                val phase = if (isCloud) TransferPhase.downloadingFromCloud else TransferPhase.preparing
                setUploadState(
                    TransferState(
                        item.id, TransferDirection.upload, phase,
                        fraction = fraction * 0.15, totalBytes = item.fileSize,
                        detail = if (isCloud) "Mengunduh dari cloud" else null,
                    )
                )
            }
        } ?: run {
            val msg = "File sumber tidak ditemukan di perangkat."
            store.updateItem(current.copy(status = ItemStatus.failed, errorMessage = msg))
            setUploadState(TransferState(item.id, TransferDirection.upload, TransferPhase.failed, errorMessage = msg, totalBytes = item.fileSize))
            return
        }
        current = store.getItem(item.id) ?: return
        val sourceFile = prepared.file
        val motionVideoFile = prepared.motionVideoFile

        // 2. Metadata dan tanggal ambil (EXIF didahulukan untuk file impor).
        if (current.metadata == null || current.metadata?.captureDate == null) {
            val extracted = withContext(Dispatchers.IO) { MetadataExtractor.extract(sourceFile, current.kind) }
            var meta = current.metadata?.mergeMissing(extracted) ?: extracted
            meta = MetadataExtractor.fillPlaceName(context, meta)
            var updated = current.copy(metadata = meta)
            if (updated.duration == null) updated = updated.copy(duration = meta.durationSeconds)
            if (current.localIdentifier == null) {
                val capture = MetadataExtractor.saneCaptureDate(meta.captureDate)
                if (capture != null) updated = updated.copy(createdAt = capture)
            }
            store.updateItem(updated)
            current = updated
        }

        // 3. Thumbnail lokal.
        if (current.thumbnailName == null && (current.kind == ItemKind.photo || current.kind == ItemKind.video)) {
            val thumb = withContext(Dispatchers.IO) {
                if (current.kind == ItemKind.video) ThumbnailMaker.fromVideoFile(sourceFile)
                else ThumbnailMaker.fromImageFile(sourceFile)
            }
            if (thumb != null) {
                val name = ThumbnailMaker.save(thumb, current.id, store.localFiles.thumbsDir)
                if (name != null) {
                    store.updateItem(current.copy(thumbnailName = name))
                    current = store.getItem(item.id) ?: return
                }
            }
        }

        // 4. SHA-256 dan ukuran.
        val primarySha = current.sha256 ?: withContext(Dispatchers.IO) { sha256Hex(sourceFile) }
        var liveComponent = current.livePhoto
        var motionSha: String? = null
        if (motionVideoFile != null) {
            motionSha = liveComponent?.sha256 ?: withContext(Dispatchers.IO) { sha256Hex(motionVideoFile) }
            val motionSize = motionVideoFile.length()
            liveComponent = LivePhotoComponent(
                fileName = current.fileName.substringBeforeLast('.') + ".motion.mp4",
                fileSize = motionSize,
                sha256 = motionSha,
                parts = liveComponent?.parts,
                telegramMessageId = liveComponent?.telegramMessageId,
                telegramFileId = liveComponent?.telegramFileId,
                botId = liveComponent?.botId,
                botUsername = liveComponent?.botUsername,
                downloadedName = liveComponent?.downloadedName,
            )
        }
        val totalSize = sourceFile.length() + (motionVideoFile?.length() ?: 0L)
        store.updateItem(
            current.copy(
                fileSize = totalSize,
                sha256 = primarySha,
                livePhoto = liveComponent,
            )
        )
        current = store.getItem(item.id) ?: return

        // 5. Upload komponen: utama lalu video pasangan.
        val speedTracker = SpeedTracker()
        val sentBytes = java.util.concurrent.atomic.AtomicLong(0)
        val shortId = current.id.take(8)
        val dateText = java.text.SimpleDateFormat("d MMM yyyy, HH:mm", Locale("id", "ID"))
            .format(java.util.Date(current.createdAt))

        suspend fun uploadComponent(
            file: File,
            displayName: String,
            existingParts: List<VaultPart>?,
            sha: String?,
            isLive: Boolean,
        ): List<VaultPart> {
            val size = file.length()
            val totalParts = max(1, ((size + CHUNK_BYTES - 1) / CHUNK_BYTES).toInt())
            val doneParts = (existingParts ?: emptyList()).filter { it.index < totalParts }.toMutableList()
            val sentBefore = doneParts.sumOf { it.size }
            sentBytes.addAndGet(sentBefore)
            val jobs = (0 until totalParts).map { index ->
                scope.async {
                    if (doneParts.any { it.index == index }) return@async null
                    uploadSemaphore.acquire()
                    try {
                        uploadPart(
                            file = file, index = index, totalParts = totalParts, size = size,
                            displayName = displayName, dateText = dateText, shortId = shortId,
                            item = current, isLive = isLive,
                            onPartProgress = { partSent ->
                                val total = sentBytes.get()
                                speedTracker.add(total)
                                val speed = speedTracker.bytesPerSecond()
                                setUploadState(
                                    TransferState(
                                        item.id, TransferDirection.upload, TransferPhase.uploading,
                                        fraction = 0.15 + 0.85 * total.toDouble() / max(totalSize, 1L),
                                        transferredBytes = total, totalBytes = totalSize,
                                        bytesPerSecond = speed,
                                        etaSeconds = speed?.let { (totalSize - total) / it },
                                        partIndex = index, partCount = totalParts,
                                    )
                                )
                            },
                            partSentBytes = { sentBytes.addAndGet(it) },
                        )
                    } finally {
                        uploadSemaphore.release()
                    }
                }
            }
            val results = jobs.awaitAll().filterNotNull()
            doneParts.addAll(results)
            return doneParts.sortedBy { it.index }
        }

        val primaryParts = uploadComponent(sourceFile, current.fileName, current.parts, primarySha, isLive = false)
        var liveParts: List<VaultPart>? = null
        if (motionVideoFile != null && liveComponent != null) {
            liveParts = uploadComponent(motionVideoFile, liveComponent.fileName, liveComponent.parts, motionSha, isLive = true)
        }

        // 6. Tandai selesai.
        val finalItem = store.getItem(item.id) ?: return
        val firstPart = primaryParts.firstOrNull()
        val updatedLive = if (liveComponent != null) {
            liveComponent.copy(
                parts = liveParts,
                telegramMessageId = liveParts?.firstOrNull()?.messageId ?: liveComponent.telegramMessageId,
                telegramFileId = liveParts?.firstOrNull()?.telegramFileId ?: liveComponent.telegramFileId,
                botId = liveParts?.firstOrNull()?.botId ?: liveComponent.botId,
                botUsername = liveParts?.firstOrNull()?.botUsername ?: liveComponent.botUsername,
            )
        } else null
        store.updateItem(
            finalItem.copy(
                status = ItemStatus.done,
                parts = primaryParts,
                telegramMessageId = firstPart?.messageId,
                telegramFileId = firstPart?.telegramFileId,
                thumbnailFileId = finalItem.thumbnailFileId,
                botId = firstPart?.botId ?: finalItem.botId,
                botUsername = firstPart?.botUsername ?: finalItem.botUsername,
                livePhoto = updatedLive,
                errorMessage = null,
            )
        )
        setUploadState(
            TransferState(item.id, TransferDirection.upload, TransferPhase.completed, fraction = 1.0, transferredBytes = totalSize, totalBytes = totalSize)
        )
        store.cleanupStaging(item.id)
    }

    /**
     * Upload satu potongan dengan retry otomatis untuk kemacetan dan 429.
     * Mengembalikan VaultPart yang tercatat, atau null bila dibatalkan.
     */
    private suspend fun uploadPart(
        file: File,
        index: Int,
        totalParts: Int,
        size: Long,
        displayName: String,
        dateText: String,
        shortId: String,
        item: VaultItem,
        isLive: Boolean,
        onPartProgress: (Long) -> Unit,
        partSentBytes: (Long) -> Unit,
    ): VaultPart? {
        val partSize = minOf(CHUNK_BYTES, size - index * CHUNK_BYTES)
        val partName = if (totalParts == 1) displayName
            else "$displayName.part${"%03d".format(index + 1)}of$totalParts"
        val caption = if (totalParts == 1) "#CloudVault\n$displayName\n$dateText"
            else "#CloudVault\n$displayName\n$dateText\nbagian ${index + 1}/$totalParts · $shortId"
        val partOffset = index * CHUNK_BYTES
        var stallRetries = 0
        var rateLimitWaits = 0
        var lastSent = 0L
        while (true) {
            if (store.isCancelRequested(item.id)) return null
            awaitUnpaused(item.id)
            val bot = pickBot() ?: run {
                delay(1000)
                continue
            }
            val api = store.apiFor(bot.id) ?: continue
            val tracker = ProgressTracker()
            val watchdog = scope.launch {
                while (true) {
                    delay(1000)
                    if (tracker.checkStall()) break
                }
            }
            try {
                gate.acquire(bot.id)
                val message = withContext(Dispatchers.IO) {
                    api.sendDocument(
                        sourceFile = file, offset = partOffset, length = partSize,
                        fileName = partName, chatId = store.channelId, caption = caption,
                        onProgress = { sent, _ ->
                            val delta = sent - lastSent
                            if (delta > 0) { partSentBytes(delta); lastSent = sent }
                            tracker.record(sent, partSize + 256)
                            if (sent >= partSize) {
                                setUploadState(
                                    TransferState(item.id, TransferDirection.upload, TransferPhase.waitingResponse, fraction = 1.0, transferredBytes = item.fileSize, totalBytes = item.fileSize)
                                )
                            } else {
                                onPartProgress(sent)
                            }
                        },
                        tracker = tracker,
                    )
                }
                watchdog.cancel()
                gate.onSuccess(bot.id)
                val fileId = message.bestFileId
                    ?: throw VaultException.Message("Telegram tidak mengembalikan file_id.")
                // Simpan thumbnail dari respons seperti app asli.
                val thumbId = message.bestThumbnailFileId
                if (thumbId != null && !isLive) {
                    val cur = store.getItem(item.id)
                    if (cur != null && cur.thumbnailFileId == null) store.updateItem(cur.copy(thumbnailFileId = thumbId))
                }
                return VaultPart(index, message.message_id, fileId, partSize, bot.id, bot.username)
            } catch (e: VaultException.RateLimited) {
                watchdog.cancel()
                gate.onRateLimited(bot.id, e.retryAfter)
                rateLimitWaits++
                if (rateLimitWaits > 20) throw VaultException.Message("Batas Telegram tercapai berulang kali. Coba lagi nanti.")
                setUploadState(
                    TransferState(
                        item.id, TransferDirection.upload, TransferPhase.waitingRateLimit,
                        retryInSeconds = e.retryAfter, totalBytes = item.fileSize,
                        detail = "Coba lagi ${e.retryAfter} dtk",
                    )
                )
                delay(e.retryAfter * 1000L + Random.nextLong(0, 3000))
                lastSent = 0L
            } catch (e: VaultException.Stalled) {
                watchdog.cancel()
                stallRetries++
                if (stallRetries > 3) throw e
                delay(3000L * stallRetries)
                lastSent = 0L
            } catch (e: IOException) {
                watchdog.cancel()
                stallRetries++
                if (stallRetries > 3) throw VaultException.Message("Jaringan terputus saat upload. Coba lagi.")
                delay(3000L * stallRetries)
                lastSent = 0L
            } catch (e: kotlinx.coroutines.CancellationException) {
                watchdog.cancel()
                throw e
            }
        }
    }

    private suspend fun awaitUnpaused(itemId: String) {
        while (store.uploadPaused.value || store.isItemPaused(itemId)) {
            if (store.isCancelRequested(itemId)) throw kotlinx.coroutines.CancellationException("Dibatalkan")
            delay(500)
        }
    }

    // MARK: Kontrol upload

    fun pauseAll() { store.setUploadPaused(true) }
    fun resumeAll() { store.setUploadPaused(false); processQueue() }
    fun stopUploads() {
        store.setUploadPaused(true)
        scope.launch {
            jobsMutex.withLock { itemJobs.values.forEach { it.cancel() } }
        }
    }

    fun pauseItem(itemId: String) {
        store.setItemPaused(itemId, true)
        scope.launch {
            jobsMutex.withLock { itemJobs[itemId]?.cancel() }
        }
        val item = store.getItem(itemId)
        if (item != null) {
            store.updateItem(item.copy(status = ItemStatus.paused))
            setUploadState(TransferState(itemId, TransferDirection.upload, TransferPhase.paused, totalBytes = item.fileSize))
        }
    }

    fun resumeItem(itemId: String) {
        store.setItemPaused(itemId, false)
        val item = store.getItem(itemId) ?: return
        if (item.status == ItemStatus.paused || item.status == ItemStatus.failed) {
            store.updateItem(item.copy(status = ItemStatus.waiting, errorMessage = null))
            processQueue()
        }
    }

    fun cancelItem(itemId: String) {
        scope.launch {
            store.markCancelRequested(itemId)
            val job = jobsMutex.withLock { itemJobs[itemId] }
            job?.cancelAndJoin()
            val item = store.getItem(itemId) ?: return@launch
            // Hapus potongan yang sudah terkirim dari channel.
            deleteSentParts(item)
            store.removeItems(setOf(itemId))
            store.cleanupStaging(itemId)
            _uploadStates.update { it - itemId }
        }
    }

    fun retryItem(itemId: String) {
        val item = store.getItem(itemId) ?: return
        store.updateItem(item.copy(status = ItemStatus.waiting, errorMessage = null, retryCount = item.retryCount + 1))
        processQueue()
    }

    fun retryAllFailed() {
        store.items.value.filter { it.status == ItemStatus.failed }.forEach { item ->
            store.updateItem(item.copy(status = ItemStatus.waiting, errorMessage = null))
        }
        processQueue()
    }

    /** Hapus antrean batch: satu mutasi indeks, satu tulis, pembersihan di latar belakang. */
    fun clearQueue(onlyFailed: Boolean) {
        scope.launch {
            if (store.isClearingQueue.value) return@launch
            store.setClearing(true)
            try {
                val targets = store.items.value.filter {
                    if (onlyFailed) it.status == ItemStatus.failed
                    else it.status in listOf(ItemStatus.waiting, ItemStatus.uploading, ItemStatus.paused, ItemStatus.failed)
                }
                if (targets.isEmpty()) return@launch
                val ids = targets.map { it.id }.toSet()
                targets.forEach { store.markCancelRequested(it.id) }
                val jobs = jobsMutex.withLock { ids.mapNotNull { itemJobs[it] } }
                jobs.forEach { it.cancel() }
                // Hapus dari indeks dalam satu operasi.
                store.removeItems(ids)
                _uploadStates.update { current -> current.filterKeys { it !in ids } }
                // Pembersihan latar belakang: staging + pesan channel yang terkirim.
                withContext(Dispatchers.IO) {
                    for (target in targets) {
                        store.cleanupStaging(target.id)
                        deleteSentParts(target)
                    }
                }
                store.setStatusMessage(
                    if (onlyFailed) "${targets.size} item gagal dihapus dari antrean."
                    else "Antrean dikosongkan, ${targets.size} item dihapus."
                )
            } finally {
                store.setClearing(false)
            }
        }
    }

    private suspend fun deleteSentParts(item: VaultItem) {
        val allParts = (item.parts ?: emptyList()) + (item.livePhoto?.parts ?: emptyList())
        if (allParts.isEmpty()) return
        val byBot = allParts.groupBy { it.botId }
        for ((botId, parts) in byBot) {
            val api = store.apiFor(botId) ?: continue
            for (part in parts) {
                try {
                    withContext(Dispatchers.IO) { api.deleteMessage(store.channelId, part.messageId) }
                    delay(300)
                } catch (_: Exception) { }
            }
        }
    }

    // MARK: Download

    fun download(itemId: String, onDone: (File?) -> Unit = {}) {
        scope.launch {
            val existing = jobsMutex.withLock { downloadJobs[itemId] }
            if (existing != null) return@launch
            val job = scope.launch {
                val file = runDownload(itemId)
                onDone(file)
            }
            jobsMutex.withLock { downloadJobs[itemId] = job }
            job.join()
            jobsMutex.withLock { downloadJobs.remove(itemId) }
        }
    }

    fun cancelDownload(itemId: String) {
        scope.launch {
            val job = jobsMutex.withLock { downloadJobs[itemId] }
            job?.cancel()
            _downloadStates.update { it - itemId }
        }
    }

    private suspend fun runDownload(itemId: String): File? {
        val item = store.getItem(itemId) ?: return null
        val local = store.localFiles
        val existing = store.downloadedFileFor(item)
        if (existing != null) return existing
        if (item.isLegacyOversize) {
            store.setStatusMessage("File lama ini ${formatBytes(item.fileSize)} tersimpan sebagai satu dokumen dan melebihi batas unduh Bot API 20 MB. Buka channel Telegram untuk mengambilnya langsung.")
            return null
        }
        val ext = item.fileName.substringAfterLast('.', "")
        val name = if (ext.isEmpty()) item.id else "${item.id}.$ext"
        val destination = File(local.downloadsDir, name)
        val speedTracker = SpeedTracker()
        val received = java.util.concurrent.atomic.AtomicLong(0)

        suspend fun downloadComponent(
            parts: List<VaultPart>?,
            singleFileId: String?,
            singleMessageBotId: String?,
            expectedSize: Long,
            expectedSha: String?,
            output: File,
            isLive: Boolean,
        ): Boolean {
            setDownloadState(TransferState(itemId, TransferDirection.download, TransferPhase.downloadingFromTelegram, totalBytes = expectedSize))
            val partFiles: List<File>
            if (!parts.isNullOrEmpty()) {
                val sorted = parts.sortedBy { it.index }
                val jobs = sorted.map { part ->
                    scope.async {
                        downloadSemaphore.acquire()
                        try {
                            val cacheFile = File(local.downloadPartsDir, "${itemId}-${if (isLive) "live-" else ""}${part.index}.part")
                            if (cacheFile.exists() && cacheFile.length() == part.size) return@async cacheFile
                            val api = store.apiFor(part.botId)
                                ?: throw VaultException.Message(store.missingBotMessage(part.botId, part.botUsername))
                            val tracker = ProgressTracker()
                            val watchdog = scope.launch {
                                while (true) { delay(1000); if (tracker.checkStall()) break }
                            }
                            try {
                                withContext(Dispatchers.IO) {
                                    api.downloadFile(part.telegramFileId, cacheFile, { sent, _ ->
                                        received.addAndGet(sent)
                                        speedTracker.add(received.get())
                                    }, tracker)
                                }
                            } finally { watchdog.cancel() }
                            cacheFile
                        } finally { downloadSemaphore.release() }
                    }
                }
                partFiles = jobs.awaitAll()
            } else {
                val fileId = singleFileId ?: throw VaultException.Message("File belum terupload, jadi belum bisa diunduh.")
                if (item.fileSize > MAX_DOWNLOAD_BYTES) {
                    throw VaultException.Message("File lama ini melebihi batas unduh Bot API 20 MB.")
                }
                val api = store.apiFor(singleMessageBotId)
                    ?: throw VaultException.Message(store.missingBotMessage(singleMessageBotId, item.botUsername))
                val tracker = ProgressTracker()
                withContext(Dispatchers.IO) {
                    api.downloadFile(fileId, output, { sent, _ ->
                        received.addAndGet(sent)
                        speedTracker.add(received.get())
                    }, tracker)
                }
                partFiles = emptyList()
            }
            if (partFiles.isNotEmpty()) {
                setDownloadState(TransferState(itemId, TransferDirection.download, TransferPhase.merging, fraction = 0.9, transferredBytes = expectedSize, totalBytes = expectedSize))
                withContext(Dispatchers.IO) {
                    val tmp = File(local.downloadsDir, "${itemId}.partial")
                    tmp.delete()
                    FileOutputStream(tmp).buffered().use { out ->
                        for (partFile in partFiles) {
                            FileInputStream(partFile).buffered().use { input -> input.copyTo(out) }
                        }
                    }
                    if (tmp.exists()) tmp.renameTo(output)
                }
            }
            setDownloadState(TransferState(itemId, TransferDirection.download, TransferPhase.verifying, fraction = 0.95, transferredBytes = expectedSize, totalBytes = expectedSize))
            val mergedSize = output.length()
            if (expectedSize > 0 && mergedSize != expectedSize) {
                output.delete()
                throw VaultException.Message("Hasil gabungan ${formatBytes(mergedSize)} tidak sama dengan ukuran asli ${formatBytes(expectedSize)}. Coba unduh lagi.")
            }
            if (expectedSha != null) {
                val actual = withContext(Dispatchers.IO) { sha256Hex(output) }
                if (actual != expectedSha) {
                    output.delete()
                    throw VaultException.Message("Verifikasi sha256 hasil gabungan gagal. Coba unduh lagi.")
                }
            }
            return true
        }

        return try {
            downloadComponent(item.parts, item.telegramFileId, item.botId, item.primaryFileSize, item.sha256, destination, isLive = false)
            var liveFile: File? = null
            val live = item.livePhoto
            if (live != null) {
                val liveName = "${item.id}-live.mp4"
                liveFile = File(local.downloadsDir, liveName)
                downloadComponent(live.parts, live.telegramFileId, live.botId, live.fileSize, live.sha256, liveFile, isLive = true)
            }
            var updated = item.copy(downloadedName = name)
            if (liveFile != null && live != null) {
                updated = updated.copy(livePhoto = live.copy(downloadedName = liveFile.name))
            }
            // Backfill tanggal ambil dari file hasil unduhan untuk item impor.
            if (item.localIdentifier == null && item.metadata?.captureDate == null && item.kind != ItemKind.file) {
                val extracted = withContext(Dispatchers.IO) { MetadataExtractor.extract(destination, item.kind) }
                var meta = updated.metadata?.mergeMissing(extracted) ?: extracted
                meta = MetadataExtractor.fillPlaceName(store.context, meta)
                updated = updated.copy(metadata = meta)
                val capture = MetadataExtractor.saneCaptureDate(meta.captureDate)
                if (capture != null) updated = updated.copy(createdAt = capture)
                if (updated.duration == null) updated = updated.copy(duration = meta.durationSeconds)
            }
            store.updateItem(updated)
            setDownloadState(TransferState(itemId, TransferDirection.download, TransferPhase.completed, fraction = 1.0, transferredBytes = item.fileSize, totalBytes = item.fileSize))
            destination
        } catch (e: kotlinx.coroutines.CancellationException) {
            setDownloadState(TransferState(itemId, TransferDirection.download, TransferPhase.cancelled, totalBytes = item.fileSize))
            null
        } catch (e: Exception) {
            val message = safeErrorText(e, store.allTokens())
            store.setStatusMessage(message)
            setDownloadState(TransferState(itemId, TransferDirection.download, TransferPhase.failed, errorMessage = message, totalBytes = item.fileSize))
            null
        }
    }
}

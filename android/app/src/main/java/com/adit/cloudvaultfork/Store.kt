package com.adit.cloudvaultfork

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import java.io.File
import java.util.Locale

/**
 * Satu sumber kebenaran state app: indeks, folder, bot, pengaturan, dan
 * mesin transfer. Semua mutasi indeks lewat sini agar tulis indeks
 * terpusat dan operasi batch tidak menulis ulang indeks per item.
 */
class VaultStore(val context: Context) {
    val secureStore = SecureStore(context)
    val localFiles = LocalFiles(context)
    val engine = TransferEngine(this)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val saveMutex = Mutex()

    private val _items = MutableStateFlow<List<VaultItem>>(emptyList())
    val items: StateFlow<List<VaultItem>> = _items.asStateFlow()
    private val _folders = MutableStateFlow<List<VaultFolder>>(emptyList())
    val folders: StateFlow<List<VaultFolder>> = _folders.asStateFlow()
    private val _bots = MutableStateFlow<List<BotAccount>>(emptyList())
    val bots: StateFlow<List<BotAccount>> = _bots.asStateFlow()

    private val _statusMessage = MutableStateFlow<String?>(null)
    val statusMessage: StateFlow<String?> = _statusMessage.asStateFlow()
    private val _isClearingQueue = MutableStateFlow(false)
    val isClearingQueue: StateFlow<Boolean> = _isClearingQueue.asStateFlow()
    private val _uploadPaused = MutableStateFlow(false)
    val uploadPaused: StateFlow<Boolean> = _uploadPaused.asStateFlow()
    private val _isScanning = MutableStateFlow(false)
    val isScanning: StateFlow<Boolean> = _isScanning.asStateFlow()

    // Pengaturan (disimpan di SharedPreferences biasa, bukan rahasia).
    var channelId: String
        get() = secureStore.getString("channelId")
        set(value) = secureStore.setString("channelId", value)
    var channelTitle: String
        get() = secureStore.getString("channelTitle")
        set(value) = secureStore.setString("channelTitle", value)
    var channelIsPublic: Boolean = false
    var isConnected: Boolean = false
    var botName: String = ""
    var autoEnabled: Boolean
        get() = secureStore.getBoolean("autoEnabled", false)
        set(value) = secureStore.setBoolean("autoEnabled", value)
    var wifiOnly: Boolean
        get() = secureStore.getBoolean("wifiOnly", true)
        set(value) = secureStore.setBoolean("wifiOnly", value)
    var includeVideo: Boolean
        get() = secureStore.getBoolean("includeVideo", true)
        set(value) = secureStore.setBoolean("includeVideo", value)
    var backfillOld: Boolean
        get() = secureStore.getBoolean("backfillOld", false)
        set(value) = secureStore.setBoolean("backfillOld", value)
    var gridColumns: Int
        get() = secureStore.getInt("gridColumns", 4)
        set(value) = secureStore.setInt("gridColumns", value)
    var appLockEnabled: Boolean
        get() = secureStore.getBoolean("appLockEnabled", false)
        set(value) = secureStore.setBoolean("appLockEnabled", value)
    var autoEnabledAt: Long
        get() = secureStore.getLong("autoEnabledAt", 0L)
        set(value) = secureStore.setLong("autoEnabledAt", value)

    private val pausedIds = mutableSetOf<String>()
    private val cancelIds = mutableSetOf<String>()
    private val sessionExcludedLocalIds = mutableSetOf<String>()
    private val stagedPaths = mutableMapOf<String, String>()
    private val apiCache = mutableMapOf<String, TelegramApi>()

    init {
        loadAll()
        loadStagedPaths()
        engine.seedStates(_items.value)
    }

    private fun loadAll() {
        _items.value = loadItems(localFiles.indexFile).map { migrate(it) }
        _folders.value = loadFolders(localFiles.foldersFile)
        _bots.value = loadBots(localFiles.botsFile)
        if (_bots.value.isNotEmpty()) {
            isConnected = true
            botName = _bots.value.firstOrNull { it.isPrimary }?.username ?: ""
        }
    }

    private fun migrate(item: VaultItem): VaultItem {
        var updated = item
        if (updated.origin == null) updated = updated.copy(origin = updated.effectiveOrigin)
        if (updated.status == ItemStatus.uploading) updated = updated.copy(status = ItemStatus.waiting)
        return updated
    }

    private fun loadStagedPaths() {
        val file = File(localFiles.baseDir, "staged.json")
        if (!file.exists()) return
        try {
val map = appJson.decodeFromString<Map<String, String>>(file.readText())
            stagedPaths.putAll(map)
        } catch (_: Exception) { }
    }

    private fun persistStagedPaths() {
        try {
            val file = File(localFiles.baseDir, "staged.json")
            atomicWrite(file, appJson.encodeToString(stagedPaths))
        } catch (_: Exception) { }
    }

    fun allTokens(): List<String> = secureStore.allTokens()

    // MARK: Persistensi indeks

    fun saveIndex() {
        scope.launch {
            saveMutex.withLock {
                withContext(Dispatchers.IO) {
                    atomicWrite(localFiles.indexFile, appJson.encodeToString(_items.value))
                }
            }
        }
    }

    private fun saveFolders() {
        scope.launch {
            withContext(Dispatchers.IO) {
                atomicWrite(localFiles.foldersFile, appJson.encodeToString(_folders.value))
            }
        }
    }

    private fun saveBots() {
        scope.launch {
            withContext(Dispatchers.IO) {
                atomicWrite(localFiles.botsFile, appJson.encodeToString(_bots.value))
            }
        }
    }

    fun getItem(id: String): VaultItem? = _items.value.firstOrNull { it.id == id }

    fun updateItem(item: VaultItem) {
        _items.update { list -> list.map { if (it.id == item.id) item else it } }
        saveIndex()
    }

    fun addItems(newItems: List<VaultItem>) {
        if (newItems.isEmpty()) return
        _items.update { it + newItems }
        saveIndex()
    }

    /** Hapus batch: satu mutasi, satu tulis indeks. */
    fun removeItems(ids: Set<String>) {
        if (ids.isEmpty()) return
        _items.update { list -> list.filter { it.id !in ids } }
        ids.forEach { stagedPaths.remove(it) }
        persistStagedPaths()
        saveIndex()
    }

    fun setStatusMessage(message: String?) { _statusMessage.value = message }
    fun setClearing(value: Boolean) { _isClearingQueue.value = value }
    fun setUploadPaused(value: Boolean) {
        _uploadPaused.value = value
        secureStore.setBoolean("uploadPaused", value)
    }

    fun isItemPaused(id: String): Boolean = pausedIds.contains(id)
    fun setItemPaused(id: String, paused: Boolean) {
        if (paused) pausedIds.add(id) else pausedIds.remove(id)
        val current = getItem(id)
        if (current != null) {
            // Status paused dipertahankan di indeks agar bertahan saat app ditutup.
        }
    }
    fun isCancelRequested(id: String): Boolean = cancelIds.contains(id)
    fun markCancelRequested(id: String) { cancelIds.add(id) }
    fun activeUploadCount(): Int = _items.value.count { it.status == ItemStatus.uploading }

    // MARK: Statistik (dihitung sekali per perubahan indeks oleh UI lewat state)

    data class CategoryStat(val category: String, val count: Int, val bytes: Long)
    fun storageStats(): List<CategoryStat> {
        val totals = mutableMapOf<String, Pair<Int, Long>>()
        for (item in _items.value) {
            if (item.status != ItemStatus.done) continue
            val (c, b) = totals[item.category] ?: (0 to 0L)
            totals[item.category] = (c + 1) to (b + item.fileSize)
        }
        return totals.map { CategoryStat(it.key, it.value.first, it.value.second) }
            .sortedByDescending { it.bytes }
    }

    // MARK: Bot dan API

    fun apiFor(botId: String?): TelegramApi? {
        val bot = _bots.value.firstOrNull { it.id == botId }
            ?: _bots.value.firstOrNull { it.isPrimary }
            ?: return null
        return apiCache.getOrPut(bot.id) {
            val token = secureStore.loadToken(SecureStore.accountName(bot.id, bot.isPrimary)) ?: return null
            TelegramApi(token) { allTokens() }
        }
    }

    fun missingBotMessage(botId: String?, recordedUsername: String?): String {
        val name = recordedUsername ?: botId ?: "bot"
        return "File ini diupload oleh @$name yang sudah tidak terdaftar. Tambahkan bot itu lagi untuk mengunduh atau menghapusnya."
    }

    fun affectedFileCount(forBot: BotAccount): Int {
        return _items.value.count { item ->
            item.botId == forBot.id ||
                (item.parts ?: emptyList()).any { it.botId == forBot.id } ||
                (item.livePhoto?.parts ?: emptyList()).any { it.botId == forBot.id }
        }
    }

    suspend fun connect(token: String, channelIdInput: String): Result<Unit> {
        return withContext(Dispatchers.IO) {
            try {
                val cleanToken = token.trim()
                val cleanChannel = channelIdInput.trim()
                val api = TelegramApi(cleanToken) { listOf(cleanToken) }
                val me = api.getMe()
                val chat = api.getChat(cleanChannel)
                val member = api.getChatMember(cleanChannel, me.id)
                if (member.status !in listOf("administrator", "creator")) {
                    return@withContext Result.failure(VaultException.Message("Bot harus jadi admin channel."))
                }
                val bot = BotAccount(id = me.id.toString(), username = me.username ?: me.first_name ?: "bot", isPrimary = true)
                secureStore.saveToken(SecureStore.accountName(bot.id, true), cleanToken)
                _bots.value = listOf(bot)
                saveBots()
                channelId = cleanChannel
                channelTitle = chat.title ?: ""
                channelIsPublic = chat.username != null
                isConnected = true
                botName = bot.username
                apiCache.clear()
                Result.success(Unit)
            } catch (e: Exception) {
                Result.failure(VaultException.Message(safeErrorText(e, listOf(token))))
            }
        }
    }

    suspend fun addBot(token: String): Result<BotAccount> {
        return withContext(Dispatchers.IO) {
            try {
                val cleanToken = token.trim()
                val api = TelegramApi(cleanToken) { allTokens() + cleanToken }
                val me = api.getMe()
                val chat = api.getChat(channelId)
                val member = api.getChatMember(channelId, me.id)
                if (member.status !in listOf("administrator", "creator")) {
                    return@withContext Result.failure(VaultException.Message("Bot tambahan harus jadi admin channel yang sama."))
                }
                if (_bots.value.any { it.id == me.id.toString() }) {
                    return@withContext Result.failure(VaultException.Message("Bot ini sudah terdaftar."))
                }
                val bot = BotAccount(id = me.id.toString(), username = me.username ?: me.first_name ?: "bot", isPrimary = false)
                secureStore.saveToken(SecureStore.accountName(bot.id, false), cleanToken)
                _bots.update { it + bot }
                saveBots()
                Result.success(bot)
            } catch (e: Exception) {
                Result.failure(VaultException.Message(safeErrorText(e, allTokens() + token)))
            }
        }
    }

    fun removeBot(bot: BotAccount) {
        secureStore.deleteToken(SecureStore.accountName(bot.id, bot.isPrimary))
        apiCache.remove(bot.id)
        _bots.update { it.filter { b -> b.id != bot.id } }
        saveBots()
        if (bot.isPrimary) { isConnected = _bots.value.isNotEmpty() }
    }

    fun disconnect() {
        _bots.value.forEach { bot -> secureStore.deleteToken(SecureStore.accountName(bot.id, bot.isPrimary)) }
        apiCache.clear()
        _bots.value = emptyList()
        saveBots()
        channelId = ""
        channelTitle = ""
        isConnected = false
        botName = ""
        secureStore.clearAll()
        // Indeks lokal ikut dihapus seperti iOS: file di channel tetap aman.
        _items.value = emptyList()
        _folders.value = emptyList()
        saveIndex(); saveFolders()
        localFiles.thumbsDir.listFiles()?.forEach { it.deleteRecursively() }
        localFiles.downloadsDir.listFiles()?.forEach { it.deleteRecursively() }
    }

    fun refreshChannelInfo() {
        scope.launch {
            try {
                val api = apiFor(null) ?: return@launch
                val chat = withContext(Dispatchers.IO) { api.getChat(channelId) }
                channelTitle = chat.title ?: channelTitle
                channelIsPublic = chat.username != null
            } catch (_: Exception) { }
        }
    }

    // MARK: Folder

    fun folderName(id: String?): String {
        if (id == null) return "Beranda"
        return _folders.value.firstOrNull { it.id == id }?.name ?: "Beranda"
    }

    fun breadcrumb(folderId: String?): List<VaultFolder> {
        val chain = mutableListOf<VaultFolder>()
        var current = folderId
        var guard = 0
        while (current != null && guard < 20) {
            val folder = _folders.value.firstOrNull { it.id == current } ?: break
            chain.add(0, folder)
            current = folder.parentId
            guard++
        }
        return chain
    }

    fun createFolder(name: String, parentId: String?): VaultFolder? {
        val trimmed = name.trim()
        if (trimmed.isEmpty()) return null
        val folder = VaultFolder(name = trimmed, parentId = parentId)
        _folders.update { it + folder }
        saveFolders()
        return folder
    }

    fun renameFolder(folder: VaultFolder, name: String) {
        val trimmed = name.trim()
        if (trimmed.isEmpty()) return
        _folders.update { list -> list.map { if (it.id == folder.id) it.copy(name = trimmed) else it } }
        saveFolders()
    }

    fun deleteFolder(folder: VaultFolder) {
        // Hapus folder tidak menghapus file: isi dan subfolder pindah ke Beranda/induk.
        val parent = folder.parentId
        _items.update { list ->
            list.map { if (it.folderId == folder.id) it.copy(folderId = parent) else it }
        }
        _folders.update { list ->
            list.map { if (it.parentId == folder.id) it.copy(parentId = parent) else it }
                .filter { it.id != folder.id }
        }
        saveIndex(); saveFolders()
    }

    fun moveItem(item: VaultItem, folderId: String?) {
        updateItem(item.copy(folderId = folderId))
    }

    fun renameItem(item: VaultItem, name: String) {
        val trimmed = name.trim()
        if (trimmed.isEmpty()) return
        updateItem(item.copy(fileName = trimmed))
    }

    fun toggleStar(item: VaultItem) {
        updateItem(item.copy(isStarred = !(item.isStarred ?: false)))
    }

    // MARK: File sumber dan staging

    fun stagedFileFor(item: VaultItem): File? {
        val rel = stagedPaths[item.id] ?: return null
        val file = File(localFiles.stagingDir, rel)
        return if (file.exists()) file else null
    }

    private fun setStagedPath(itemId: String, file: File) {
        stagedPaths[itemId] = file.name
        persistStagedPaths()
    }

    fun cleanupStaging(itemId: String) {
        stagedPaths.remove(itemId)
        persistStagedPaths()
        localFiles.stagingDir.listFiles()?.filter { it.name.startsWith(itemId) }?.forEach { it.delete() }
    }

    /**
     * Siapkan file sumber untuk upload. Galeri: salin dari MediaStore
     * (termasuk unduhan dari cloud bila aset belum lokal). File: pakai
     * salinan staging yang dibuat saat impor.
     */
    fun resolveSourceFile(item: VaultItem, onProgress: (Double, Boolean) -> Unit): PreparedSource? {
        stagedFileFor(item)?.let { file ->
            return PreparedSource(file, motionVideoFor(file))
        }
        val localId = item.localIdentifier ?: return null
        val dest = File(localFiles.stagingDir, "${item.id}-${item.fileName.replace("/", "_")}")
        val prepared = MediaStoreHelper.copyAssetToStaging(context, localId, dest) { _, isCloud ->
            onProgress(-1.0, isCloud)
        } ?: return null
        setStagedPath(item.id, dest)
        return prepared
    }

    private fun motionVideoFor(file: File): File? {
        val size = MotionPhoto.pairedVideoSize(file) ?: return null
        if (size <= 1024) return null
        val dest = File(localFiles.stagingDir, file.name + ".motion.mp4")
        return if (MotionPhoto.extractPairedVideo(file, size, dest)) dest else null
    }

    /** Impor file dari picker/share sheet ke staging + antrean. */
    suspend fun addImportedFile(
        source: File,
        fileName: String,
        folderId: String?,
        origin: String,
        localIdentifier: String? = null,
        kindOverride: ItemKind? = null,
    ): VaultItem? {
        return withContext(Dispatchers.IO) {
            if (!source.exists() || source.length() == 0L) return@withContext null
            val id = java.util.UUID.randomUUID().toString()
            val staged = File(localFiles.stagingDir, "$id-${fileName.replace("/", "_")}")
            source.copyTo(staged, overwrite = true)
            val kind = kindOverride ?: kindForFile(fileName)
            val hash = sha256Hex(staged)
            // Dedupe per origin berdasarkan hash.
            if (hash != null) {
                val duplicate = _items.value.firstOrNull {
                    it.sha256 == hash && it.effectiveOrigin == origin && it.status != ItemStatus.cancelled
                }
                if (duplicate != null) {
                    staged.delete()
                    return@withContext null
                }
            }
            val item = VaultItem(
                id = id,
                localIdentifier = localIdentifier,
                fileName = fileName,
                kind = kind,
                createdAt = System.currentTimeMillis(),
                fileSize = staged.length(),
                source = if (origin == "files") "file" else "manual",
                sha256 = hash,
                folderId = folderId,
                origin = origin,
            )
            setStagedPath(id, staged)
            addItems(listOf(item))
            item
        }
    }

    /** Impor entri dari share sheet: file sudah disalin ke inbox oleh receiver. */
    suspend fun importShareInbox() {
        withContext(Dispatchers.IO) {
            val inbox = localFiles.shareInboxDir
            val entries = inbox.listFiles()?.filter { it.isDirectory } ?: return@withContext
            for (entry in entries) {
                try {
                    val metaFile = File(entry, "meta.json")
                    if (!metaFile.exists()) continue
                    val meta = appJson.decodeFromString<ShareEntryMeta>(metaFile.readText())
                    val claimed = File(inbox, entry.name + ".claimed")
                    if (!entry.renameTo(claimed)) continue
                    val dataFile = File(claimed, "data")
                    if (dataFile.exists()) {
                        addImportedFile(dataFile, meta.fileName, meta.folderId, meta.origin)
                    }
                    claimed.deleteRecursively()
                } catch (_: Exception) { }
            }
        }
    }

    // MARK: Unduhan lokal

    fun downloadedFileFor(item: VaultItem): File? {
        val name = item.downloadedName ?: return null
        val file = File(localFiles.downloadsDir, name)
        return if (file.exists()) file else null
    }

    fun downloadedLiveFileFor(item: VaultItem): File? {
        val name = item.livePhoto?.downloadedName ?: return null
        val file = File(localFiles.downloadsDir, name)
        return if (file.exists()) file else null
    }

    // MARK: Hapus item

    suspend fun deleteItem(item: VaultItem) {
        withContext(Dispatchers.IO) {
            val allParts = (item.parts ?: emptyList()) + (item.livePhoto?.parts ?: emptyList())
            val byBot = allParts.groupBy { it.botId }
            for ((botId, parts) in byBot) {
                val api = apiFor(botId) ?: continue
                for (part in parts) {
                    try { api.deleteMessage(channelId, part.messageId) } catch (_: Exception) { }
                }
            }
            item.thumbnailName?.let { File(localFiles.thumbsDir, it).delete() }
            downloadedFileFor(item)?.delete()
            downloadedLiveFileFor(item)?.delete()
            cleanupStaging(item.id)
        }
        removeItems(setOf(item.id))
    }

    // MARK: Pindai galeri (upload otomatis)

    fun scanPhotoLibrary() {
        if (_isScanning.value) return
        scope.launch {
            _isScanning.value = true
            try {
                val assets = withContext(Dispatchers.IO) {
                    MediaStoreHelper.queryAssets(context, onlyImages = !includeVideo)
                }
                val known = _items.value.filter { it.isGalleryOrigin }.mapNotNull { it.localIdentifier }.toSet()
                val since = if (backfillOld) 0L else autoEnabledAt.takeIf { it > 0 } ?: System.currentTimeMillis()
                val newItems = mutableListOf<VaultItem>()
                for (asset in assets) {
                    if (asset.id in known) continue
                    if (sessionExcludedLocalIds.contains(asset.id)) continue
                    if (asset.dateAdded < since) continue
                    val kind = if (asset.isVideo) ItemKind.video else ItemKind.photo
                    newItems.add(
                        VaultItem(
                            localIdentifier = asset.id,
                            fileName = asset.fileName,
                            kind = kind,
                            createdAt = asset.dateAdded,
                            fileSize = asset.size,
                            source = "auto",
                            duration = if (asset.isVideo) asset.durationMs / 1000.0 else null,
                            origin = "gallery",
                        )
                    )
                }
                if (newItems.isNotEmpty()) addItems(newItems)
                if (wifiAllowed()) engine.processQueue()
            } finally {
                _isScanning.value = false
            }
        }
    }

    fun wifiAllowed(): Boolean {
        if (!wifiOnly) return true
        return try {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val network = cm.activeNetwork ?: return false
            val caps = cm.getNetworkCapabilities(network) ?: return false
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
        } catch (_: Exception) { true }
    }

    fun applyAutoEnabled(enabled: Boolean) {
        autoEnabled = enabled
        if (enabled && autoEnabledAt == 0L) autoEnabledAt = System.currentTimeMillis()
        if (enabled) {
            UploadWorker.schedule(context, wifiOnly)
            scanPhotoLibrary()
        } else {
            UploadWorker.cancel(context)
        }
    }

    // MARK: Ekspor/impor indeks

    fun exportIndex(): File {
        val payload = IndexExport(
            channelTitle = channelTitle.ifEmpty { null },
            items = _items.value,
            folders = _folders.value,
        )
        val stamp = java.text.SimpleDateFormat("yyyy-MM-dd", Locale("id", "ID")).format(java.util.Date())
        val file = File(context.cacheDir, "CloudVaultFork-indeks-$stamp.json")
        atomicWrite(file, appJson.encodeToString(payload))
        return file
    }

    fun parseIndexImport(file: File): IndexExport {
        val decoded = try {
            appJson.decodeFromString<IndexExport>(file.readText())
        } catch (_: Exception) {
            throw VaultException.Message("File itu bukan ekspor indeks CloudVault Fork yang valid.")
        }
        if (decoded.version < 1 || decoded.items.any { it.fileName.isEmpty() }) {
            throw VaultException.Message("Isi file indeks tidak valid.")
        }
        return decoded
    }

    fun applyIndexImport(payload: IndexExport, merge: Boolean) {
        if (merge) {
            val knownIds = _items.value.map { it.id }.toSet()
            val knownHashes = _items.value.mapNotNull { it.sha256 }.toSet()
            val knownFileIds = _items.value.mapNotNull { it.telegramFileId }.toSet()
            val additions = payload.items.filter { item ->
                !knownIds.contains(item.id) &&
                    !(item.sha256 != null && knownHashes.contains(item.sha256)) &&
                    !(item.telegramFileId != null && knownFileIds.contains(item.telegramFileId))
            }
            val knownFolderIds = _folders.value.map { it.id }.toSet()
            val folderAdditions = payload.folders.filter { !knownFolderIds.contains(it.id) }
            _items.update { it + additions }
            _folders.update { it + folderAdditions }
        } else {
            _items.value = payload.items
            _folders.value = payload.folders
        }
        val validFolderIds = _folders.value.map { it.id }.toSet()
        _items.update { list ->
            list.map { item ->
                var updated = item
                if (updated.folderId != null && !validFolderIds.contains(updated.folderId)) updated = updated.copy(folderId = null)
                if (updated.status == ItemStatus.uploading) updated = updated.copy(status = ItemStatus.waiting)
                if (updated.origin == null) updated = updated.copy(origin = updated.effectiveOrigin)
                updated
            }
        }
        saveIndex(); saveFolders()
        setStatusMessage(if (merge) "Indeks digabung. Total ${_items.value.size} item." else "Indeks diganti. Total ${_items.value.size} item.")
        engine.processQueue()
    }

    fun cacheSizeBytes(): Long = localFiles.cacheSizeBytes()
    fun clearCache() { localFiles.clearCache() }
}

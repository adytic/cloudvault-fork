package com.adit.cloudvaultfork

import android.Manifest
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

@Composable
fun TransferScreen(store: VaultStore) {
    val items by store.items.collectAsState()
    val uploadStates by store.engine.uploadStates.collectAsState()
    val downloadStates by store.engine.downloadStates.collectAsState()
    val uploadPaused by store.uploadPaused.collectAsState()
    val isClearing by store.isClearingQueue.collectAsState()
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var showMenu by remember { mutableStateOf(false) }
    var confirmClear by remember { mutableStateOf<Boolean?>(null) }
    var autoEnabled by remember { mutableStateOf(store.autoEnabled) }
    var includeVideo by remember { mutableStateOf(store.includeVideo) }
    var wifiOnly by remember { mutableStateOf(store.wifiOnly) }
    var backfillOld by remember { mutableStateOf(store.backfillOld) }
    var targetFolder by remember { mutableStateOf<String?>(null) }
    var showFolderPicker by remember { mutableStateOf(false) }

    val queueItems = items.filter { it.status in listOf(ItemStatus.waiting, ItemStatus.uploading, ItemStatus.paused) }
    val failedItems = items.filter { it.status == ItemStatus.failed }
    val doneCount = items.count { it.status == ItemStatus.done }
    val remaining = queueItems.size
    val totalBytes = items.filter { it.status == ItemStatus.done }.sumOf { it.fileSize } +
        queueItems.sumOf { it.fileSize }
    val doneBytes = items.filter { it.status == ItemStatus.done }.sumOf { it.fileSize } +
        queueItems.sumOf { (uploadStates[it.id]?.transferredBytes ?: 0L) }
    val overallFraction = if (totalBytes > 0) doneBytes.toDouble() / totalBytes else 1.0

    val photoPicker = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(20)) { uris ->
        scope.launch { importUris(context, store, uris, "gallery", null) }
    }
    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        scope.launch { importUris(context, store, uris, "files", targetFolder) }
    }
    val permissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { granted ->
        if (granted.values.any { it }) store.scanPhotoLibrary()
    }

    LazyColumn(Modifier.fillMaxSize().padding(horizontal = 12.dp)) {
        item {
            Spacer(Modifier.height(8.dp))
            Card(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(12.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(38.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(progress = { overallFraction.toFloat() }, modifier = Modifier.size(38.dp))
                            Text("↑", style = MaterialTheme.typography.labelSmall)
                        }
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Text(
                                when {
                                    isClearing -> "Menghapus antrean..."
                                    uploadPaused -> "Upload dijeda"
                                    remaining > 0 -> "Mencadangkan"
                                    failedItems.isNotEmpty() -> "Upload gagal sebagian"
                                    else -> "Semua terbackup"
                                },
                                style = MaterialTheme.typography.titleMedium,
                            )
                            Text("$remaining tersisa · $doneCount terbackup", style = MaterialTheme.typography.bodySmall)
                        }
                        if (uploadPaused) {
                            IconButton(onClick = { store.engine.resumeAll() }) {
                                Icon(Icons.Filled.PlayArrow, contentDescription = "Lanjutkan")
                            }
                        } else {
                            IconButton(onClick = { store.engine.pauseAll() }, enabled = remaining > 0) {
                                Icon(Icons.Filled.Pause, contentDescription = "Jeda")
                            }
                        }
                        Box {
                            IconButton(onClick = { showMenu = true }) {
                                Icon(Icons.Filled.MoreVert, contentDescription = "Menu")
                            }
                            DropdownMenu(showMenu, { showMenu = false }) {
                                DropdownMenuItem(text = { Text("Berhenti") }, leadingIcon = { Icon(Icons.Filled.Stop, null) }, onClick = {
                                    store.engine.stopUploads(); showMenu = false
                                })
                                DropdownMenuItem(text = { Text("Coba lagi yang gagal") }, leadingIcon = { Icon(Icons.Filled.Refresh, null) }, onClick = {
                                    store.engine.retryAllFailed(); showMenu = false
                                })
                                DropdownMenuItem(text = { Text("Hapus antrean") }, onClick = { confirmClear = false; showMenu = false })
                                DropdownMenuItem(text = { Text("Hapus yang gagal") }, onClick = { confirmClear = true; showMenu = false })
                            }
                        }
                    }
                    Spacer(Modifier.height(8.dp))
                    LinearProgressIndicator(progress = { overallFraction.toFloat() }, modifier = Modifier.fillMaxWidth())
                }
            }
            Spacer(Modifier.height(12.dp))
        }

        val running = queueItems.filter { uploadStates[it.id]?.phase?.isActive == true || it.status == ItemStatus.uploading }
        val queued = queueItems.filter { it !in running }
        val activeDownloads = items.filter { downloadStates[it.id]?.phase?.isActive == true }
        if (running.isNotEmpty() || activeDownloads.isNotEmpty()) {
            item { Text("Berjalan", style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(vertical = 4.dp)) }
            items((running + activeDownloads).distinctBy { it.id }.take(50), key = { it.id }) { item ->
                TransferRow(store, item, uploadStates[item.id], downloadStates[item.id])
            }
            item {
                val total = (running + activeDownloads).distinctBy { it.id }.size
                if (total > 50) Text("+${total - 50} lainnya", style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(4.dp))
                Spacer(Modifier.height(8.dp))
            }
        }
        if (queued.isNotEmpty()) {
            item { Text("Antrean", style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(vertical = 4.dp)) }
            items(queued.take(50), key = { it.id }) { item ->
                TransferRow(store, item, uploadStates[item.id], null)
            }
            item {
                if (queued.size > 50) Text("+${queued.size - 50} lainnya", style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(4.dp))
                Spacer(Modifier.height(8.dp))
            }
        }
        if (failedItems.isNotEmpty()) {
            item { Text("Gagal", style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(vertical = 4.dp)) }
            items(failedItems.take(50), key = { it.id }) { item ->
                TransferRow(store, item, uploadStates[item.id], null)
            }
            item { Spacer(Modifier.height(8.dp)) }
        }

        item {
            Text("Tambah", style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(vertical = 4.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = { photoPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo)) }) {
                    Text("Foto/video")
                }
                OutlinedButton(onClick = { filePicker.launch(arrayOf("*/*")) }) {
                    Text("File")
                }
                Box {
                    OutlinedButton(onClick = { showFolderPicker = true }) {
                        Text("Folder: ${store.folderName(targetFolder)}")
                    }
                    DropdownMenu(showFolderPicker, { showFolderPicker = false }) {
                        DropdownMenuItem(text = { Text("Beranda") }, onClick = { targetFolder = null; showFolderPicker = false })
                        store.folders.collectAsState().value.forEach { folder ->
                            DropdownMenuItem(text = { Text(folder.name) }, onClick = { targetFolder = folder.id; showFolderPicker = false })
                        }
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
            Text("Upload otomatis", style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(vertical = 4.dp))
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("Upload dari galeri", Modifier.weight(1f))
                Switch(autoEnabled, {
                    autoEnabled = it
                    if (it) {
                        val perms = if (Build.VERSION.SDK_INT >= 33) {
                            arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)
                        } else {
                            arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
                        }
                        val allGranted = perms.all { p -> ContextCompat.checkSelfPermission(context, p) == PackageManager.PERMISSION_GRANTED }
                        if (!allGranted) permissionLauncher.launch(perms) else store.applyAutoEnabled(true)
                    } else store.applyAutoEnabled(false)
                })
            }
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("Sertakan video", Modifier.weight(1f))
                Switch(includeVideo, { includeVideo = it; store.includeVideo = it })
            }
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("Wi-Fi saja", Modifier.weight(1f))
                Switch(wifiOnly, { wifiOnly = it; store.wifiOnly = it })
            }
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("Upload juga foto lama", Modifier.weight(1f))
                Switch(backfillOld, { backfillOld = it; store.backfillOld = it })
            }
            Row {
                OutlinedButton(onClick = { store.scanPhotoLibrary() }) { Text("Pindai galeri sekarang") }
                Spacer(Modifier.width(8.dp))
                OutlinedButton(onClick = { store.engine.processQueue() }) { Text("Jalankan antrean") }
            }
            Spacer(Modifier.height(24.dp))
        }
    }

    confirmClear?.let { onlyFailed ->
        val count = if (onlyFailed) failedItems.size else queueItems.size + failedItems.size
        AlertDialog(
            onDismissRequest = { confirmClear = null },
            title = { Text(if (onlyFailed) "Hapus yang gagal?" else "Hapus antrean?") },
            text = {
                Text(
                    "$count item akan dihapus dari antrean. Item yang sedang berjalan dihentikan dulu. Potongan yang sudah terkirim ikut dihapus dari channel. Item terbackup dan file asli di perangkat tidak disentuh. Bila upload otomatis masih aktif, item yang belum terbackup bisa masuk antrean lagi pada sesi berikutnya."
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    store.engine.clearQueue(onlyFailed)
                    confirmClear = null
                }) { Text("Hapus") }
            },
            dismissButton = { TextButton(onClick = { confirmClear = null }) { Text("Batal") } },
        )
    }
}

@Composable
fun TransferRow(store: VaultStore, item: VaultItem, uploadState: TransferState?, downloadState: TransferState?) {
    val state = downloadState?.takeIf { it.phase.isActive || it.phase == TransferPhase.failed } ?: uploadState
    val phase = state?.phase
    val scope = rememberCoroutineScope()
    Column(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            ItemThumbnail(item, store, Modifier.size(44.dp))
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(item.fileName, maxLines = 1, style = MaterialTheme.typography.bodyMedium)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        when (phase) {
                            TransferPhase.waitingRateLimit -> "Coba lagi ${state?.retryInSeconds ?: 0} dtk"
                            null -> item.status.label
                            else -> phase.label
                        },
                        style = MaterialTheme.typography.bodySmall,
                        color = if (phase == TransferPhase.failed) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Spacer(Modifier.width(8.dp))
                    Text(
                        state?.percentText ?: "0%",
                        style = MaterialTheme.typography.bodySmall,
                        modifier = Modifier.width(44.dp),
                    )
                }
                LinearProgressIndicator(
                    progress = { (state?.fraction ?: 0.0).toFloat() },
                    modifier = Modifier.fillMaxWidth(),
                )
                val metrics = buildString {
                    val transferred = state?.transferredBytes ?: 0L
                    val total = state?.totalBytes ?: item.fileSize
                    if (total > 0) append("${formatBytes(transferred)} dari ${formatBytes(total)}")
                    state?.bytesPerSecond?.let { append(" · ${formatBytes(it.toLong())}/detik") }
                    state?.etaSeconds?.let { if (it > 0) append(" · sisa ~${formatDuration(it)}") }
                }
                if (metrics.isNotEmpty()) Text(metrics, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                state?.errorMessage?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error) }
            }
            Spacer(Modifier.width(8.dp))
            when {
                phase == TransferPhase.failed || item.status == ItemStatus.failed -> {
                    IconButton(onClick = { store.engine.retryItem(item.id) }, modifier = Modifier.size(40.dp)) {
                        Icon(Icons.Filled.Refresh, contentDescription = "Coba lagi")
                    }
                }
                item.status == ItemStatus.paused -> {
                    IconButton(onClick = { store.engine.resumeItem(item.id) }, modifier = Modifier.size(40.dp)) {
                        Icon(Icons.Filled.PlayArrow, contentDescription = "Lanjutkan")
                    }
                }
                phase?.isActive == true || item.status == ItemStatus.uploading -> {
                    IconButton(onClick = { store.engine.pauseItem(item.id) }, modifier = Modifier.size(40.dp)) {
                        Icon(Icons.Filled.Pause, contentDescription = "Jeda")
                    }
                }
            }
            IconButton(onClick = { store.engine.cancelItem(item.id) }, modifier = Modifier.size(40.dp)) {
                Icon(Icons.Filled.Cancel, contentDescription = "Batal", tint = MaterialTheme.colorScheme.error)
            }
        }
    }
}

private suspend fun importUris(
    context: android.content.Context,
    store: VaultStore,
    uris: List<Uri>,
    origin: String,
    folderId: String?,
) {
    withContext(Dispatchers.IO) {
        for (uri in uris) {
            try {
                val name = queryDisplayName(context, uri) ?: "file-${System.currentTimeMillis()}"
                val tmp = File.createTempFile("import-", null, context.cacheDir)
                context.contentResolver.openInputStream(uri)?.use { input ->
                    tmp.outputStream().buffered().use { input.copyTo(it) }
                }
                if (tmp.length() == 0L) { tmp.delete(); continue }
                store.addImportedFile(tmp, name, folderId, origin)
                tmp.delete()
            } catch (_: Exception) { }
        }
        store.engine.processQueue()
    }
}

private fun queryDisplayName(context: android.content.Context, uri: Uri): String? {
    return try {
        context.contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) cursor.getString(0) else null
        } ?: uri.lastPathSegment
    } catch (_: Exception) { uri.lastPathSegment }
}

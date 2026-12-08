package com.adit.cloudvaultfork

import android.content.Intent
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Save
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.AssistChip
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

private fun dayTitle(millis: Long): String {
    val cal = Calendar.getInstance()
    val today = Calendar.getInstance()
    val itemCal = Calendar.getInstance().apply { timeInMillis = millis }
    return when {
        itemCal.get(Calendar.YEAR) == today.get(Calendar.YEAR) &&
            itemCal.get(Calendar.DAY_OF_YEAR) == today.get(Calendar.DAY_OF_YEAR) -> "Hari ini"
        itemCal.get(Calendar.YEAR) == today.get(Calendar.YEAR) &&
            itemCal.get(Calendar.DAY_OF_YEAR) == today.get(Calendar.DAY_OF_YEAR) - 1 -> "Kemarin"
        else -> SimpleDateFormat("d MMMM yyyy", Locale("id", "ID")).format(Date(millis))
    }
}

private fun monthTitle(millis: Long): String =
    SimpleDateFormat("MMMM yyyy", Locale("id", "ID")).format(Date(millis))

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun GalleryScreen(store: VaultStore, onOpenTransfer: () -> Unit) {
    val items by store.items.collectAsState()
    val uploadStates by store.engine.uploadStates.collectAsState()
    var query by remember { mutableStateOf("") }
    var filter by remember { mutableStateOf("Semua") }
    var columns by remember { mutableStateOf(store.gridColumns) }
    var viewerIndex by remember { mutableStateOf<Int?>(null) }
    var infoItem by remember { mutableStateOf<VaultItem?>(null) }
    var deleteItem by remember { mutableStateOf<VaultItem?>(null) }
    var showColumnsMenu by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    val galleryItems = remember(items, query, filter) {
        items.filter { it.isGalleryOrigin }
            .filter {
                when (filter) {
                    "Foto" -> it.kind == ItemKind.photo
                    "Video" -> it.kind == ItemKind.video
                    else -> true
                }
            }
            .filter {
                if (query.isBlank()) true
                else {
                    val q = query.lowercase()
                    it.fileName.lowercase().contains(q) ||
                        (it.metadata?.deviceName?.lowercase()?.contains(q) == true) ||
                        (it.metadata?.placeName?.lowercase()?.contains(q) == true) ||
                        (it.metadata?.formatName?.lowercase()?.contains(q) == true) ||
                        it.category.lowercase().contains(q)
                }
            }
            .sortedByDescending { it.createdAt }
    }

    val activeCount = items.count { it.status == ItemStatus.uploading || it.status == ItemStatus.waiting }

    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(
                query, { query = it }, Modifier.weight(1f),
                placeholder = { Text("Cari nama, perangkat, tempat, format") }, singleLine = true,
            )
            Spacer(Modifier.width(8.dp))
            Box {
                TextButton(onClick = { showColumnsMenu = true }) { Text("$columns kolom") }
                DropdownMenu(showColumnsMenu, { showColumnsMenu = false }) {
                    (2..6).forEach { n ->
                        DropdownMenuItem(text = { Text("$n kolom") }, onClick = {
                            columns = n; store.gridColumns = n; showColumnsMenu = false
                        })
                    }
                }
            }
        }
        Row(Modifier.padding(horizontal = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf("Semua", "Foto", "Video").forEach { label ->
                FilterChip(filter == label, { filter = label }, { Text(label) })
            }
        }
        val activeState = uploadStates.values.firstOrNull { it.phase.isActive }
        if (activeState != null) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("${activeState.phase.label} · ${activeState.percentText}", style = MaterialTheme.typography.bodySmall)
                    LinearProgressIndicator(progress = { activeState.fraction.toFloat() }, modifier = Modifier.fillMaxWidth())
                }
                TextButton(onClick = onOpenTransfer) { Text("Transfer") }
            }
        }
        if (galleryItems.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(if (query.isBlank()) "Belum ada foto terbackup." else "Tidak ada hasil.")
            }
            return@Column
        }
        // Grup per bulan lalu per hari, grid persegi rapat.
        val months = galleryItems.groupBy { monthTitle(it.createdAt) }
        LazyColumn(Modifier.fillMaxSize()) {
            months.forEach { (month, monthItems) ->
                stickyHeader {
                    Text(month, Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.background).padding(12.dp), style = MaterialTheme.typography.titleMedium)
                }
                val days = monthItems.groupBy { dayTitle(it.createdAt) }
                days.forEach { (day, dayItems) ->
                    item {
                        Text(day, Modifier.padding(horizontal = 12.dp, vertical = 6.dp), style = MaterialTheme.typography.titleSmall)
                    }
                    item {
                        LazyVerticalGrid(
                            columns = GridCells.Fixed(columns),
                            modifier = Modifier.fillMaxWidth().height((((dayItems.size + columns - 1) / columns) * 120).dp),
                            horizontalArrangement = Arrangement.spacedBy(2.dp),
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                            userScrollEnabled = false,
                        ) {
                            items(dayItems, key = { it.id }) { item ->
                                val state = uploadStates[item.id]
                                Box(
                                    Modifier.aspectRatio(1f).combinedClickable(
                                        onClick = { viewerIndex = galleryItems.indexOf(item) },
                                        onLongClick = { infoItem = item },
                                    )
                                ) {
                                    ItemThumbnail(item, store, Modifier.fillMaxSize())
                                    val showPhase = state != null && state.phase != TransferPhase.completed &&
                                        item.status != ItemStatus.done
                                    if (showPhase) {
                                        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.35f)), contentAlignment = Alignment.Center) {
                                            Text(state!!.percentText, color = Color.White, style = MaterialTheme.typography.labelMedium)
                                        }
                                    }
                                    Row(Modifier.align(Alignment.BottomStart).padding(4.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                        if (item.isLivePhoto) Badge("LIVE")
                                        item.duration?.let { Badge(formatDuration(it)) }
                                        if (state?.phase == TransferPhase.downloadingFromCloud) Badge("Cloud ${state.percentText}")
                                        if (item.status == ItemStatus.failed) Badge("Gagal")
                                        if (item.status == ItemStatus.paused) Badge("Jeda")
                                    }
                                    if (item.isStarred == true) {
                                        Text("★", Modifier.align(Alignment.TopEnd).padding(4.dp), color = Color.White)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    viewerIndex?.let { index ->
        ViewerDialog(store, galleryItems, index, onDismiss = { viewerIndex = null }, onInfo = { infoItem = it }, onDelete = { deleteItem = it })
    }
    infoItem?.let { item ->
        InfoDialog(store, item, onDismiss = { infoItem = null })
    }
    deleteItem?.let { item ->
        AlertDialog(
            onDismissRequest = { deleteItem = null },
            title = { Text("Hapus ${item.fileName}?") },
            text = { Text("Pesan yang sudah terkirim ke Telegram ikut dihapus. File asli di perangkat tidak disentuh.") },
            confirmButton = {
                TextButton(onClick = {
                    scope.launch { store.deleteItem(item) }
                    deleteItem = null
                }) { Text("Hapus") }
            },
            dismissButton = { TextButton(onClick = { deleteItem = null }) { Text("Batal") } },
        )
    }
}

@Composable
private fun Badge(text: String) {
    Box(Modifier.background(Color.Black.copy(alpha = 0.6f), androidx.compose.foundation.shape.RoundedCornerShape(4.dp)).padding(horizontal = 4.dp, vertical = 2.dp)) {
        Text(text, color = Color.White, style = MaterialTheme.typography.labelSmall)
    }
}

@Composable
fun ViewerDialog(
    store: VaultStore,
    items: List<VaultItem>,
    startIndex: Int,
    onDismiss: () -> Unit,
    onInfo: (VaultItem) -> Unit,
    onDelete: (VaultItem) -> Unit,
) {
    val pagerState = rememberPagerState(initialPage = startIndex, pageCount = { items.size })
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var downloading by remember { mutableStateOf(false) }
    var downloadError by remember { mutableStateOf<String?>(null) }
    var playingMotion by remember { mutableStateOf(false) }
    val downloadStates by store.engine.downloadStates.collectAsState()

    AlertDialog(
        onDismissRequest = onDismiss,
        modifier = Modifier.fillMaxSize(),
        text = {
            Column(Modifier.fillMaxSize()) {
                val item = items[pagerState.currentPage]
                val downloaded = store.downloadedFileFor(item)
                val downloadState = downloadStates[item.id]
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    IconButton(onClick = onDismiss) { Icon(Icons.Filled.Close, contentDescription = "Tutup") }
                    Text(item.fileName, Modifier.weight(1f), maxLines = 1)
                    IconButton(onClick = { onInfo(item) }) { Icon(Icons.Filled.Info, contentDescription = "Info") }
                    IconButton(onClick = { onDelete(item) }) { Icon(Icons.Filled.Delete, contentDescription = "Hapus") }
                }
                Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                    when {
                        item.kind == ItemKind.video && downloaded != null -> {
                            AndroidView(
                                factory = { ctx ->
                                    android.widget.VideoView(ctx).apply {
                                        setVideoPath(downloaded.absolutePath)
                                        setOnPreparedListener { it.isLooping = true; start() }
                                    }
                                },
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                        downloaded != null && item.kind == ItemKind.photo -> {
                            var scale by remember(item.id) { mutableStateOf(1f) }
                            var offset by remember(item.id) { mutableStateOf(Offset.Zero) }
                            Box(
                                Modifier.fillMaxSize().pointerInput(item.id) {
                                    detectTransformGestures { _, pan, zoom, _ ->
                                        scale = (scale * zoom).coerceIn(1f, 5f)
                                        offset += pan
                                    }
                                },
                                contentAlignment = Alignment.Center,
                            ) {
                                AsyncImage(
                                    model = downloaded, contentDescription = item.fileName,
                                    modifier = Modifier.fillMaxSize().graphicsLayer(scaleX = scale, scaleY = scale, translationX = offset.x, translationY = offset.y),
                                    contentScale = androidx.compose.ui.layout.ContentScale.Fit,
                                )
                                if (item.isLivePhoto) {
                                    val liveFile = store.downloadedLiveFileFor(item)
                                    if (liveFile != null) {
                                        IconButton(
                                            onClick = { playingMotion = !playingMotion },
                                            modifier = Modifier.align(Alignment.BottomCenter).padding(16.dp),
                                        ) {
                                            Icon(if (playingMotion) Icons.Filled.Pause else Icons.Filled.PlayArrow, contentDescription = "Putar Live Photo", tint = Color.White, modifier = Modifier.size(40.dp))
                                        }
                                        if (playingMotion) {
                                            AndroidView(
                                                factory = { ctx ->
                                                    android.widget.VideoView(ctx).apply {
                                                        setVideoPath(liveFile.absolutePath)
                                                        setOnPreparedListener { start() }
                                                        setOnCompletionListener { playingMotion = false }
                                                    }
                                                },
                                                modifier = Modifier.fillMaxSize(),
                                            )
                                        }
                                    }
                                }
                            }
                        }
                        downloadState?.phase?.isActive == true -> {
                            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                CircularProgressIndicator()
                                Spacer(Modifier.height(8.dp))
                                Text("${downloadState!!.phase.label} ${downloadState!!.percentText}")
                                TextButton(onClick = { store.engine.cancelDownload(item.id) }) { Text("Batal unduh") }
                            }
                        }
                        else -> {
                            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                ItemThumbnail(item, store, Modifier.size(180.dp))
                                Spacer(Modifier.height(12.dp))
                                downloadError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                                Spacer(Modifier.height(8.dp))
                                if (item.status == ItemStatus.done) {
                                    Button(onClick = {
                                        downloading = true; downloadError = null
                                        store.engine.download(item.id) { file ->
                                            downloading = false
                                            if (file == null) downloadError = "Unduhan gagal. Coba lagi."
                                        }
                                    }, enabled = !downloading) { Text("Unduh untuk melihat") }
                                } else {
                                    Text("Item belum terbackup.")
                                }
                            }
                        }
                    }
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                    IconButton(onClick = {
                        scope.launch {
                            val file = downloaded ?: run {
                                var result: File? = null
                                store.engine.download(item.id) { result = it }
                                result
                            }
                            if (file != null) {
                                val uri = openUriForItem(context, store, item)
                                if (uri != null) {
                                    val intent = Intent(Intent.ACTION_SEND).apply {
                                        type = mimeTypeFor(item.fileName)
                                        putExtra(Intent.EXTRA_STREAM, uri)
                                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    }
                                    context.startActivity(Intent.createChooser(intent, "Bagikan"))
                                }
                            }
                        }
                    }) { Icon(Icons.Filled.Share, contentDescription = "Bagikan") }
                    IconButton(onClick = {
                        scope.launch {
                            val file = downloaded ?: run {
                                var result: File? = null
                                store.engine.download(item.id) { result = it }
                                result
                            }
                            if (file != null) {
                                withContext(Dispatchers.IO) {
                                    try {
                                        val values = android.content.ContentValues().apply {
                                            put(android.provider.MediaStore.MediaColumns.DISPLAY_NAME, item.fileName)
                                            put(android.provider.MediaStore.MediaColumns.MIME_TYPE, mimeTypeFor(item.fileName))
                                            put(android.provider.MediaStore.MediaColumns.RELATIVE_PATH, "Download/CloudVaultFork")
                                        }
                                        val collection = if (item.kind == ItemKind.video) android.provider.MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                                            else if (item.kind == ItemKind.photo) android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                                            else android.provider.MediaStore.Downloads.EXTERNAL_CONTENT_URI
                                        val uri = context.contentResolver.insert(collection, values)
                                        if (uri != null) {
                                            context.contentResolver.openOutputStream(uri)?.use { out ->
                                                file.inputStream().copyTo(out)
                                            }
                                            store.setStatusMessage("Disimpan ke galeri/unduhan perangkat.")
                                        }
                                    } catch (e: Exception) {
                                        store.setStatusMessage("Gagal menyimpan: ${safeErrorText(e, store.allTokens())}")
                                    }
                                }
                            }
                        }
                    }) { Icon(Icons.Filled.Save, contentDescription = "Simpan") }
                    IconButton(onClick = {
                        scope.launch {
                            var result: File? = downloaded
                            if (result == null) store.engine.download(item.id) { result = it }
                            if (result != null) store.setStatusMessage("File tersimpan di cache unduhan app.")
                        }
                    }) { Icon(Icons.Filled.Download, contentDescription = "Unduh") }
                    IconButton(onClick = {
                        scope.launch {
                            val current = store.getItem(item.id)
                            if (current != null) store.engine.retryItem(item.id)
                        }
                    }) { Icon(Icons.Filled.Refresh, contentDescription = "Coba lagi") }
                }
            }
        },
        confirmButton = {},
    )
}

@Composable
fun InfoDialog(store: VaultStore, item: VaultItem, onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    var itemState by remember { mutableStateOf(item) }
    LaunchedEffect(item.id) {
        // Backfill metadata susulan bila file lokal tersedia.
        if (itemState.metadata == null) {
            val file = store.downloadedFileFor(itemState) ?: store.stagedFileFor(itemState)
            if (file != null) {
                val extracted = withContext(Dispatchers.IO) { MetadataExtractor.extract(file, itemState.kind) }
                val meta = itemState.metadata?.mergeMissing(extracted) ?: extracted
                val filled = MetadataExtractor.fillPlaceName(store.context, meta)
                val updated = itemState.copy(metadata = filled)
                store.updateItem(updated)
                itemState = updated
            }
        }
    }
    val meta = itemState.metadata
    val dateFormat = SimpleDateFormat("d MMMM yyyy, HH:mm", Locale("id", "ID"))
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(itemState.fileName) },
        text = {
            Column {
                Text("Tanggal ambil: ${dateFormat.format(Date(itemState.createdAt))}")
                if (itemState.addedAt - itemState.createdAt > 60_000) {
                    Text("Tanggal upload: ${dateFormat.format(Date(itemState.addedAt))}")
                }
                Text("Ukuran: ${formatBytes(itemState.fileSize)}")
                Text("Kategori: ${itemState.category}")
                Text("Asal: ${itemState.originLabel}")
                if (itemState.isLivePhoto) Text("Motion Photo / Live Photo")
                itemState.partCount.takeIf { it > 0 }?.let { Text("Potongan: $it") }
                Text("Status: ${itemState.status.label}")
                meta?.let { m ->
                    m.deviceName?.let { Text("Perangkat: $it") }
                    m.formatName?.let { Text("Format: $it") }
                    if (m.pixelWidth != null && m.pixelHeight != null) {
                        Text("Dimensi: ${m.pixelWidth} × ${m.pixelHeight} (${m.megapixels?.let { "%.1f".format(it) } ?: "-"} MP)")
                    }
                    m.lensModel?.let { Text("Lensa: $it") }
                    val specs = listOfNotNull(
                        m.iso?.let { "ISO $it" },
                        m.focalLengthMM?.let { "${it.toInt()} mm" },
                        m.aperture?.let { "f/$it" },
                        m.shutterSeconds?.let { if (it < 1) "1/${(1 / it).toInt()} dtk" else "$it dtk" },
                        m.exposureBiasEV?.let { "$it EV" },
                    )
                    if (specs.isNotEmpty()) Text(specs.joinToString(" · "))
                    m.durationSeconds?.let { Text("Durasi: ${formatDuration(it)}${m.frameRate?.let { fps -> " · ${fps.toInt()} fps" } ?: ""}") }
                    m.placeName?.let { Text("Tempat: $it") }
                    if (m.latitude != null && m.longitude != null) {
                        Text("Koordinat: ${m.latitude}, ${m.longitude}")
                    }
                    m.assetTraits?.takeIf { it.isNotEmpty() }?.let { Text("Ciri: ${it.joinToString(", ")}") }
                }
                itemState.errorMessage?.let { Text("Error: $it", color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text("Tutup") } },
    )
}

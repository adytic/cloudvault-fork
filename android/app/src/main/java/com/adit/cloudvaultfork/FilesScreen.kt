package com.adit.cloudvaultfork

import android.content.Intent
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.CreateNewFolder
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.DriveFileRenameOutline
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.StarBorder
import androidx.compose.material.icons.filled.ViewList
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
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
import kotlinx.coroutines.launch
import java.io.File

@Composable
fun FilesScreen(store: VaultStore) {
    val items by store.items.collectAsState()
    val folders by store.folders.collectAsState()
    val uploadStates by store.engine.uploadStates.collectAsState()
    var currentFolder by remember { mutableStateOf<String?>(null) }
    var query by remember { mutableStateOf("") }
    var categoryFilter by remember { mutableStateOf<String?>(null) }
    var starredOnly by remember { mutableStateOf(false) }
    var isGrid by remember { mutableStateOf(false) }
    var sortMode by remember { mutableStateOf("Tanggal") }
    var menuItem by remember { mutableStateOf<VaultItem?>(null) }
    var showFolderMenu by remember { mutableStateOf(false) }
    var folderDialog by remember { mutableStateOf<Pair<String, VaultFolder?>?>(null) }
    var deleteFolder by remember { mutableStateOf<VaultFolder?>(null) }
    var renameItem by remember { mutableStateOf<VaultItem?>(null) }
    var moveItem by remember { mutableStateOf<VaultItem?>(null) }
    var infoItem by remember { mutableStateOf<VaultItem?>(null) }
    var deleteItem by remember { mutableStateOf<VaultItem?>(null) }
    var renameText by remember { mutableStateOf("") }
    var folderNameText by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current

    val folderItems = items.filter { it.isFilesOrigin }
    val visible = remember(folderItems, currentFolder, query, categoryFilter, starredOnly, sortMode) {
        var list = folderItems.filter { it.folderId == currentFolder }
        if (query.isNotBlank()) {
            val q = query.lowercase()
            list = list.filter {
                it.fileName.lowercase().contains(q) ||
                    (it.metadata?.deviceName?.lowercase()?.contains(q) == true) ||
                    (it.metadata?.placeName?.lowercase()?.contains(q) == true)
            }
        }
        if (categoryFilter != null) list = list.filter { it.category == categoryFilter }
        if (starredOnly) list = list.filter { it.isStarred == true }
        when (sortMode) {
            "Nama" -> list.sortedBy { it.fileName.lowercase() }
            "Ukuran" -> list.sortedByDescending { it.fileSize }
            else -> list.sortedByDescending { it.createdAt }
        }
    }
    val subfolders = folders.filter { it.parentId == currentFolder }
    val totalBytes = folderItems.filter { it.status == ItemStatus.done }.sumOf { it.fileSize }

    Box(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize()) {
            // Breadcrumb
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = { currentFolder = null }) { Text("Beranda") }
                store.breadcrumb(currentFolder).forEach { folder ->
                    Text(" / ")
                    TextButton(onClick = { currentFolder = folder.id }) { Text(folder.name) }
                }
                Spacer(Modifier.weight(1f))
                IconButton(onClick = { isGrid = !isGrid }) {
                    Icon(if (isGrid) Icons.Filled.ViewList else Icons.Filled.GridView, contentDescription = "Tampilan")
                }
            }
            Text(
                "${folderItems.count { it.status == ItemStatus.done }} file · ${formatBytes(totalBytes)}",
                Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.bodySmall,
            )
            OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), placeholder = { Text("Cari file") }, singleLine = true)
            Row(Modifier.padding(horizontal = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FilterChip(starredOnly, { starredOnly = !starredOnly }, { Text("Bintang") })
                listOf("Images", "Videos", "Audio", "PDFs", "Documents", "Archives").forEach { cat ->
                    FilterChip(categoryFilter == cat, { categoryFilter = if (categoryFilter == cat) null else cat }, { Text(cat) })
                }
            }
            Row(Modifier.padding(horizontal = 12.dp, vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf("Tanggal", "Nama", "Ukuran").forEach { mode ->
                    FilterChip(sortMode == mode, { sortMode = mode }, { Text(mode) })
                }
            }
            if (subfolders.isEmpty() && visible.isEmpty()) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text("Folder ini kosong.")
                }
            } else if (isGrid) {
                LazyVerticalGrid(columns = GridCells.Fixed(3), modifier = Modifier.fillMaxSize().padding(8.dp)) {
                    items(subfolders, key = { it.id }) { folder ->
                        Column(Modifier.clickable { currentFolder = folder.id }.padding(8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                            Icon(Icons.Filled.Folder, contentDescription = null, modifier = Modifier.size(48.dp))
                            Text(folder.name, maxLines = 2)
                        }
                    }
                    items(visible, key = { it.id }) { item ->
                        Column(Modifier.clickable { infoItem = item }.padding(8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                            ItemThumbnail(item, store, Modifier.size(72.dp))
                            Text(item.fileName, maxLines = 2)
                            Text(formatBytes(item.fileSize), style = MaterialTheme.typography.bodySmall)
                        }
                    }
                }
            } else {
                LazyColumn(Modifier.fillMaxSize()) {
                    items(subfolders, key = { it.id }) { folder ->
                        ListItem(
                            headlineContent = { Text(folder.name) },
                            leadingContent = { Icon(Icons.Filled.Folder, contentDescription = null) },
                            modifier = Modifier.clickable { currentFolder = folder.id },
                            trailingContent = {
                                IconButton(onClick = { deleteFolder = folder }) {
                                    Icon(Icons.Filled.Delete, contentDescription = "Hapus folder")
                                }
                            },
                        )
                    }
                    items(visible, key = { it.id }) { item ->
                        val state = uploadStates[item.id]
                        ListItem(
                            headlineContent = { Text(item.fileName, maxLines = 1) },
                            supportingContent = {
                                Text(
                                    "${formatBytes(item.fileSize)} · ${item.status.label}" +
                                        (state?.takeIf { it.phase.isActive }?.let { " · ${it.percentText}" } ?: "")
                                )
                            },
                            leadingContent = { ItemThumbnail(item, store, Modifier.size(44.dp)) },
                            trailingContent = {
                                Row {
                                    IconButton(onClick = { store.toggleStar(item) }) {
                                        Icon(if (item.isStarred == true) Icons.Filled.Star else Icons.Filled.StarBorder, contentDescription = "Bintang")
                                    }
                                    IconButton(onClick = { menuItem = item }) {
                                        Icon(Icons.Filled.MoreVert, contentDescription = "Menu")
                                    }
                                }
                            },
                            modifier = Modifier.clickable { infoItem = item },
                        )
                    }
                }
            }
        }
        FloatingActionButton(
            onClick = { showFolderMenu = true },
            modifier = Modifier.align(Alignment.BottomEnd).padding(16.dp),
        ) { Icon(Icons.Filled.Add, contentDescription = "Tambah") }
        DropdownMenu(showFolderMenu, { showFolderMenu = false }) {
            DropdownMenuItem(text = { Text("Buat folder") }, leadingIcon = { Icon(Icons.Filled.CreateNewFolder, null) }, onClick = {
                folderNameText = ""
                folderDialog = "create" to null
                showFolderMenu = false
            })
            DropdownMenuItem(text = { Text("Upload ke folder ini ada di tab Transfer") }, onClick = { showFolderMenu = false })
        }
    }

    menuItem?.let { item ->
        DropdownMenu(true, { menuItem = null }) {
            DropdownMenuItem(text = { Text("Unduh") }, leadingIcon = { Icon(Icons.Filled.Download, null) }, onClick = {
                menuItem = null
                store.engine.download(item.id)
            })
            DropdownMenuItem(text = { Text("Bagikan") }, leadingIcon = { Icon(Icons.Filled.Share, null) }, onClick = {
                menuItem = null
                scope.launch {
                    var file: File? = store.downloadedFileFor(item)
                    if (file == null) store.engine.download(item.id) { file = it }
                    file?.let {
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
            })
            DropdownMenuItem(text = { Text("Info") }, leadingIcon = { Icon(Icons.Filled.Info, null) }, onClick = { menuItem = null; infoItem = item })
            DropdownMenuItem(text = { Text("Ubah nama") }, leadingIcon = { Icon(Icons.Filled.DriveFileRenameOutline, null) }, onClick = {
                renameText = item.fileName; renameItem = item; menuItem = null
            })
            DropdownMenuItem(text = { Text("Pindah folder") }, leadingIcon = { Icon(Icons.Filled.ArrowUpward, null) }, onClick = { moveItem = item; menuItem = null })
            DropdownMenuItem(text = { Text("Coba lagi") }, onClick = { menuItem = null; store.engine.retryItem(item.id) })
            DropdownMenuItem(text = { Text("Hapus") }, leadingIcon = { Icon(Icons.Filled.Delete, null) }, onClick = { menuItem = null; deleteItem = item })
        }
    }
    folderDialog?.let { (mode, folder) ->
        AlertDialog(
            onDismissRequest = { folderDialog = null },
            title = { Text(if (mode == "create") "Buat folder" else "Ubah nama folder") },
            text = {
                OutlinedTextField(folderNameText, { folderNameText = it }, label = { Text("Nama folder") }, singleLine = true)
            },
            confirmButton = {
                TextButton(onClick = {
                    if (mode == "create") store.createFolder(folderNameText, currentFolder)
                    else if (folder != null) store.renameFolder(folder, folderNameText)
                    folderDialog = null
                }) { Text("Simpan") }
            },
            dismissButton = { TextButton(onClick = { folderDialog = null }) { Text("Batal") } },
        )
    }
    deleteFolder?.let { folder ->
        AlertDialog(
            onDismissRequest = { deleteFolder = null },
            title = { Text("Hapus folder ${folder.name}?") },
            text = { Text("Isi dan subfolder pindah ke folder induk. File tidak ikut terhapus.") },
            confirmButton = { TextButton(onClick = { store.deleteFolder(folder); if (currentFolder == folder.id) currentFolder = folder.parentId; deleteFolder = null }) { Text("Hapus") } },
            dismissButton = { TextButton(onClick = { deleteFolder = null }) { Text("Batal") } },
        )
    }
    renameItem?.let { item ->
        AlertDialog(
            onDismissRequest = { renameItem = null },
            title = { Text("Ubah nama") },
            text = { OutlinedTextField(renameText, { renameText = it }, singleLine = true) },
            confirmButton = { TextButton(onClick = { store.renameItem(item, renameText); renameItem = null }) { Text("Simpan") } },
            dismissButton = { TextButton(onClick = { renameItem = null }) { Text("Batal") } },
        )
    }
    moveItem?.let { item ->
        AlertDialog(
            onDismissRequest = { moveItem = null },
            title = { Text("Pindah ke folder") },
            text = {
                Column {
                    TextButton(onClick = { store.moveItem(item, null); moveItem = null }) { Text("Beranda") }
                    folders.forEach { folder ->
                        TextButton(onClick = { store.moveItem(item, folder.id); moveItem = null }) { Text(folder.name) }
                    }
                }
            },
            confirmButton = {},
        )
    }
    infoItem?.let { item -> InfoDialog(store, item) { infoItem = null } }
    deleteItem?.let { item ->
        AlertDialog(
            onDismissRequest = { deleteItem = null },
            title = { Text("Hapus ${item.fileName}?") },
            text = { Text("Pesan yang sudah terkirim ke Telegram ikut dihapus. File asli di perangkat tidak disentuh.") },
            confirmButton = { TextButton(onClick = { scope.launch { store.deleteItem(item) }; deleteItem = null }) { Text("Hapus") } },
            dismissButton = { TextButton(onClick = { deleteItem = null }) { Text("Batal") } },
        )
    }
}

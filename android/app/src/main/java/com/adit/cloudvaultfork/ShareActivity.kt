package com.adit.cloudvaultfork

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import java.io.File
import java.util.UUID

@Serializable
data class ShareEntryMeta(
    val fileName: String,
    val origin: String,
    val folderId: String? = null,
)

/**
 * Share sheet Android. Receiver ini tidak memegang token Telegram dan tidak
 * mengupload langsung: file disalin ke kotak masuk bersama, lalu app utama
 * memasukkannya ke antrean upload yang sama saat dibuka.
 */
class ShareActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val store = VaultStore(applicationContext)
        val uris = when (intent?.action) {
            Intent.ACTION_SEND -> listOfNotNull(intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java))
            Intent.ACTION_SEND_MULTIPLE -> intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java) ?: emptyList()
            else -> emptyList()
        }
        val allMedia = uris.isNotEmpty() && uris.all { uri ->
            val type = contentResolver.getType(uri) ?: ""
            type.startsWith("image/") || type.startsWith("video/")
        }
        setContent {
            MaterialTheme {
                ShareSheetScreen(store, uris, allMedia) { finish() }
            }
        }
    }
}

@Composable
private fun ShareSheetScreen(store: VaultStore, uris: List<Uri>, allMedia: Boolean, onDone: () -> Unit) {
    var origin by remember { mutableStateOf(if (allMedia) "gallery" else "files") }
    var folderId by remember { mutableStateOf<String?>(null) }
    var showFolders by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var done by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val context = androidx.compose.ui.platform.LocalContext.current
    val folders by store.folders.collectAsState()
    var names by remember { mutableStateOf<List<String>>(emptyList()) }

    LaunchedEffect(uris) {
        names = withContext(Dispatchers.IO) {
            uris.map { uri ->
                try {
                    context.contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                        if (cursor.moveToFirst()) cursor.getString(0) else uri.lastPathSegment ?: "file"
                    } ?: (uri.lastPathSegment ?: "file")
                } catch (_: Exception) { uri.lastPathSegment ?: "file" }
            }
        }
    }

    Column(Modifier.padding(16.dp)) {
        Text("CloudVault Fork", style = MaterialTheme.typography.headlineSmall)
        Spacer(Modifier.height(8.dp))
        Row {
            FilterChip(origin == "gallery", { if (allMedia) origin = "gallery" }, { Text("Galeri") }, enabled = allMedia)
            Spacer(Modifier.height(0.dp))
            androidx.compose.foundation.layout.Spacer(Modifier.padding(end = 8.dp))
            FilterChip(origin == "files", { origin = "files" }, { Text("File") })
        }
        if (!allMedia) Text("Lampiran campuran hanya bisa masuk File.", style = MaterialTheme.typography.bodySmall)
        Spacer(Modifier.height(8.dp))
        if (origin == "files") {
            androidx.compose.foundation.layout.Box {
                OutlinedButton(onClick = { showFolders = true }) {
                    Text("Folder: ${store.folderName(folderId)}")
                }
                DropdownMenu(showFolders, { showFolders = false }) {
                    DropdownMenuItem(text = { Text("Beranda") }, onClick = { folderId = null; showFolders = false })
                    folders.forEach { folder ->
                        DropdownMenuItem(text = { Text(folder.name) }, onClick = { folderId = folder.id; showFolders = false })
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
        }
        LazyColumn(Modifier.weight(1f)) {
            items(names) { name -> Text(name, Modifier.padding(vertical = 2.dp)) }
        }
        error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        if (done) Text("Disimpan ke antrean. Upload berjalan saat app dibuka.")
        Spacer(Modifier.height(8.dp))
        Row {
            Button(
                onClick = {
                    busy = true
                    scope.launch {
                        val result = withContext(Dispatchers.IO) { saveToInbox(store, context, uris, names, origin, folderId) }
                        busy = false
                        if (result) done = true else error = "Sebagian file gagal disalin. Coba lagi."
                        if (result) {
                            withContext(Dispatchers.IO) { store.importShareInbox() }
                            onDone()
                        }
                    }
                },
                enabled = !busy && uris.isNotEmpty(),
            ) { Text(if (busy) "Menyimpan..." else "Upload") }
            Spacer(Modifier.padding(end = 8.dp))
            OutlinedButton(onClick = onDone) { Text("Batal") }
        }
    }
}

private fun saveToInbox(
    store: VaultStore,
    context: android.content.Context,
    uris: List<Uri>,
    names: List<String>,
    origin: String,
    folderId: String?,
): Boolean {
    var anySaved = false
    for ((index, uri) in uris.withIndex()) {
        try {
            val entryId = UUID.randomUUID().toString()
            val tmpDir = File(store.localFiles.shareInboxDir, "$entryId.tmp")
            tmpDir.mkdirs()
            val dataFile = File(tmpDir, "data")
            var copied = 0L
            context.contentResolver.openInputStream(uri)?.buffered()?.use { input ->
                dataFile.outputStream().buffered().use { out ->
                    val buf = ByteArray(1024 * 1024)
                    var n: Int
                    while (input.read(buf).also { n = it } > 0) { out.write(buf, 0, n); copied += n }
                }
            } ?: continue
            if (copied == 0L) { tmpDir.deleteRecursively(); continue }
            val meta = ShareEntryMeta(
                fileName = names.getOrNull(index) ?: "file",
                origin = origin,
                folderId = folderId,
            )
            File(tmpDir, "meta.json").writeText(appJson.encodeToString(meta), Charsets.UTF_8)
            val finalDir = File(store.localFiles.shareInboxDir, entryId)
            if (tmpDir.renameTo(finalDir)) anySaved = true else tmpDir.deleteRecursively()
        } catch (_: Exception) { }
    }
    return anySaved
}

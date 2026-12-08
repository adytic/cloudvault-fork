package com.adit.cloudvaultfork

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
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
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import java.io.File

@Composable
fun SetupScreen(store: VaultStore) {
    var token by remember { mutableStateOf("") }
    var channelId by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    LazyColumn(Modifier.fillMaxSize().padding(16.dp)) {
        item {
            Text("CloudVault Fork", style = MaterialTheme.typography.headlineMedium)
            Spacer(Modifier.height(8.dp))
            Text("Cadangkan foto dan video ke channel Telegram milikmu sendiri. File dikirim sebagai dokumen asli tanpa kompresi. File besar dipecah otomatis per 19 MB.")
            Spacer(Modifier.height(16.dp))
            Text("Cara menyiapkan", style = MaterialTheme.typography.titleMedium)
            Spacer(Modifier.height(8.dp))
            Text("1. Buka @BotFather di Telegram, kirim /newbot, ikuti panduannya sampai dapat token bot.")
            Text("2. Buat channel privat baru untuk menyimpan cadangan.")
            Text("3. Tambahkan bot sebagai admin channel, beri izin mengirim dan menghapus pesan.")
            Text("4. Cari channel ID, biasanya diawali -100. Teruskan satu pesan dari channel ke @userinfobot.")
            Spacer(Modifier.height(16.dp))
            OutlinedTextField(token, { token = it }, Modifier.fillMaxWidth(), label = { Text("Token bot") }, visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password), singleLine = true)
            Spacer(Modifier.height(8.dp))
            OutlinedTextField(channelId, { channelId = it }, Modifier.fillMaxWidth(), label = { Text("Channel ID") }, singleLine = true)
            Spacer(Modifier.height(12.dp))
            error?.let { Text(it, color = MaterialTheme.colorScheme.error); Spacer(Modifier.height(8.dp)) }
            Button(
                onClick = {
                    busy = true; error = null
                    scope.launch {
                        val result = store.connect(token, channelId)
                        busy = false
                        result.onFailure { error = safeErrorText(it, listOf(token)) }
                    }
                },
                enabled = !busy && token.isNotBlank() && channelId.isNotBlank(),
                modifier = Modifier.fillMaxWidth(),
            ) { if (busy) CircularProgressIndicator(Modifier.padding(end = 8.dp)) else Text("Validasi dan hubungkan") }
            Spacer(Modifier.height(12.dp))
            Text("Token disimpan terenkripsi di perangkat ini dan hanya dipakai untuk bicara ke api.telegram.org. Gallery hanya menampilkan file yang diupload dari app ini di perangkat ini, karena Bot API tidak bisa membaca riwayat channel.", style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
fun SettingsScreen(store: VaultStore) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val bots by store.bots.collectAsState()
    var newBotToken by remember { mutableStateOf("") }
    var botError by remember { mutableStateOf<String?>(null) }
    var botBusy by remember { mutableStateOf(false) }
    var pendingRemoveBot by remember { mutableStateOf<BotAccount?>(null) }
    var showDisconnect by remember { mutableStateOf(false) }
    var showImportConfirm by remember { mutableStateOf<IndexExport?>(null) }
    var importMerge by remember { mutableStateOf(true) }
    var appLock by remember { mutableStateOf(store.appLockEnabled) }
    var autoEnabled by remember { mutableStateOf(store.autoEnabled) }
    var includeVideo by remember { mutableStateOf(store.includeVideo) }
    var wifiOnly by remember { mutableStateOf(store.wifiOnly) }
    var backfillOld by remember { mutableStateOf(store.backfillOld) }
    val stats = store.storageStats()
    val totalDone = store.items.collectAsState().value.filter { it.status == ItemStatus.done }
    val cacheBytes = remember { store.cacheSizeBytes() }
    var cacheBytesState by remember { mutableStateOf(cacheBytes) }

    val exportLauncher = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            try {
                val file = store.exportIndex()
                context.contentResolver.openOutputStream(uri)?.use { out -> file.inputStream().copyTo(out) }
                store.setStatusMessage("Indeks diekspor tanpa token.")
            } catch (e: Exception) {
                store.setStatusMessage("Gagal mengekspor indeks: ${safeErrorText(e, store.allTokens())}")
            }
        }
    }
    val importLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            try {
                val tmp = File.createTempFile("index-import", ".json", context.cacheDir)
                context.contentResolver.openInputStream(uri)?.use { input -> tmp.outputStream().use { input.copyTo(it) } }
                showImportConfirm = store.parseIndexImport(tmp)
            } catch (e: Exception) {
                store.setStatusMessage(safeErrorText(e, store.allTokens()))
            }
        }
    }

    LazyColumn(Modifier.fillMaxSize().padding(16.dp)) {
        item {
            Text("Pengaturan", style = MaterialTheme.typography.headlineMedium)
            Spacer(Modifier.height(12.dp))
            Text("Penyimpanan", style = MaterialTheme.typography.titleMedium)
            Card(Modifier.fillMaxWidth().padding(top = 8.dp)) {
                Column(Modifier.padding(12.dp)) {
                    Text("${totalDone.size} file terbackup · ${formatBytes(totalDone.sumOf { it.fileSize })}")
                    Spacer(Modifier.height(8.dp))
                    stats.forEach { stat ->
                        Row(Modifier.fillMaxWidth().padding(vertical = 2.dp)) {
                            Text(stat.category, Modifier.weight(1f))
                            Text("${stat.count} · ${formatBytes(stat.bytes)}")
                        }
                        LinearProgressIndicator(
                            progress = { (stat.bytes.toDouble() / maxOf(1L, totalDone.sumOf { it.fileSize })).toFloat() },
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Spacer(Modifier.height(4.dp))
                    }
                    if (stats.isEmpty()) Text("Belum ada file terbackup.")
                }
            }
            Spacer(Modifier.height(16.dp))
            Text("Koneksi Telegram", style = MaterialTheme.typography.titleMedium)
            Spacer(Modifier.height(4.dp))
            Text("Channel: ${store.channelTitle.ifEmpty { store.channelId }}")
            if (store.channelIsPublic) {
                Text("Peringatan: channel ini publik. Siapa pun yang tahu username channel bisa melihat file cadangan.", color = MaterialTheme.colorScheme.error)
            }
            Spacer(Modifier.height(12.dp))
            Text("Bot Telegram", style = MaterialTheme.typography.titleMedium)
            Spacer(Modifier.height(4.dp))
        }
        items(bots.size) { index ->
            val bot = bots[index]
            ListItem(
                headlineContent = { Text("@${bot.username}") },
                supportingContent = { Text(if (bot.isPrimary) "Bot utama" else "Bot tambahan") },
                trailingContent = {
                    if (!bot.isPrimary) {
                        IconButton(onClick = { pendingRemoveBot = bot }) {
                            Icon(Icons.Filled.Delete, contentDescription = "Hapus bot")
                        }
                    }
                },
            )
        }
        item {
            OutlinedTextField(newBotToken, { newBotToken = it }, Modifier.fillMaxWidth(), label = { Text("Token bot tambahan") }, visualTransformation = PasswordVisualTransformation(), singleLine = true)
            botError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            Spacer(Modifier.height(8.dp))
            Button(
                onClick = {
                    botBusy = true; botError = null
                    scope.launch {
                        val result = store.addBot(newBotToken)
                        botBusy = false
                        result.onSuccess { newBotToken = "" }
                        result.onFailure { botError = safeErrorText(it, store.allTokens()) }
                    }
                },
                enabled = !botBusy && newBotToken.isNotBlank(),
            ) { Text("Tambah bot") }
            Text("Bot tambahan harus jadi admin channel yang sama. Upload dirotasi antar bot, jadi batas rate per bot tidak cepat tercapai. Token hanya disimpan terenkripsi di perangkat ini.", style = MaterialTheme.typography.bodySmall)
            Spacer(Modifier.height(16.dp))
            Text("Keamanan", style = MaterialTheme.typography.titleMedium)
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("Kunci app dengan biometrik atau kode sandi", Modifier.weight(1f))
                Switch(appLock, { appLock = it; store.appLockEnabled = it })
            }
            Text("Saat aktif, app terkunci setiap masuk background dan layar privasi menutup isi galeri di app switcher.", style = MaterialTheme.typography.bodySmall)
            Spacer(Modifier.height(8.dp))
            Row {
                OutlinedButton(onClick = { exportLauncher.launch("CloudVaultFork-indeks.json") }) { Text("Ekspor indeks") }
                Spacer(Modifier.width(8.dp))
                OutlinedButton(onClick = { importLauncher.launch(arrayOf("application/json")) }) { Text("Impor indeks") }
            }
            Text("Ekspor indeks tidak berisi token bot, tetapi berisi ID pesan dan file Telegram. Bot API tidak bisa membangun ulang daftar file dari riwayat channel, jadi ekspor ini penting sebelum ganti perangkat.", style = MaterialTheme.typography.bodySmall)
            Spacer(Modifier.height(16.dp))
            Text("Upload otomatis", style = MaterialTheme.typography.titleMedium)
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("Aktif", Modifier.weight(1f))
                Switch(autoEnabled, { autoEnabled = it; store.applyAutoEnabled(it) })
            }
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("Sertakan video", Modifier.weight(1f))
                Switch(includeVideo, { includeVideo = it; store.includeVideo = it })
            }
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("Wi-Fi saja", Modifier.weight(1f))
                Switch(wifiOnly, { wifiOnly = it; store.wifiOnly = it; if (autoEnabled) UploadWorker.schedule(context, it) })
            }
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("Upload juga foto lama yang sudah ada", Modifier.weight(1f))
                Switch(backfillOld, { backfillOld = it; store.backfillOld = it })
            }
            Text("Android tidak menjamin upload berjalan real-time di background. Antrean dilanjutkan saat app dibuka atau saat WorkManager memberi waktu.", style = MaterialTheme.typography.bodySmall)
            Spacer(Modifier.height(16.dp))
            Text("Penyimpanan lokal", style = MaterialTheme.typography.titleMedium)
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("Cache: ${formatBytes(cacheBytesState)}", Modifier.weight(1f))
                OutlinedButton(onClick = { store.clearCache(); cacheBytesState = 0 }) { Text("Hapus cache") }
            }
            Text("Menghapus cache tidak menghapus file di channel Telegram.", style = MaterialTheme.typography.bodySmall)
            Spacer(Modifier.height(16.dp))
            Text("Batasan yang perlu diketahui", style = MaterialTheme.typography.titleMedium)
            Text("Bot API membatasi upload 50 MB dan unduh 20 MB per dokumen. File besar dipecah otomatis per 19 MB dan digabung lagi saat diunduh, lengkap dengan verifikasi sha256.")
            Text("Batas rate bot Telegram: sekitar 1 pesan per detik ke satu chat. Pengiriman diberi jeda minimum 1,1 detik yang naik adaptif saat kena 429, dan respons 429 ditunggu sesuai retry_after.")
            Spacer(Modifier.height(16.dp))
            OutlinedButton(onClick = { showDisconnect = true }, modifier = Modifier.fillMaxWidth()) { Text("Putuskan dan hapus data lokal", color = MaterialTheme.colorScheme.error) }
            Spacer(Modifier.height(32.dp))
        }
    }

    pendingRemoveBot?.let { bot ->
        val affected = store.affectedFileCount(bot)
        AlertDialog(
            onDismissRequest = { pendingRemoveBot = null },
            title = { Text("Hapus bot @${bot.username}?") },
            text = {
                Text(
                    if (affected > 0) "Bot ini masih memiliki $affected file terbackup. Tanpa bot ini, file tersebut tidak bisa diunduh atau dihapus dari app sampai bot ditambahkan lagi. Tokennya dihapus dari penyimpanan terenkripsi."
                    else "Token bot ini dihapus dari penyimpanan terenkripsi."
                )
            },
            confirmButton = { TextButton(onClick = { store.removeBot(bot); pendingRemoveBot = null }) { Text("Hapus") } },
            dismissButton = { TextButton(onClick = { pendingRemoveBot = null }) { Text("Batal") } },
        )
    }
    if (showDisconnect) {
        AlertDialog(
            onDismissRequest = { showDisconnect = false },
            title = { Text("Putuskan koneksi?") },
            text = { Text("Token, indeks gallery, thumbnail, dan unduhan di perangkat ini dihapus. File yang sudah ada di channel Telegram tetap aman.") },
            confirmButton = { TextButton(onClick = { store.disconnect(); showDisconnect = false }) { Text("Putuskan") } },
            dismissButton = { TextButton(onClick = { showDisconnect = false }) { Text("Batal") } },
        )
    }
    showImportConfirm?.let { payload ->
        AlertDialog(
            onDismissRequest = { showImportConfirm = null },
            title = { Text("Impor indeks") },
            text = { Text("File berisi ${payload.items.size} item dan ${payload.folders.size} folder. Gabung menambahkan yang belum ada. Ganti menimpa indeks sekarang, file di channel Telegram tidak ikut terhapus.") },
            confirmButton = {
                Column {
                    TextButton(onClick = { store.applyIndexImport(payload, true); showImportConfirm = null }) { Text("Gabung") }
                    TextButton(onClick = { store.applyIndexImport(payload, false); showImportConfirm = null }) { Text("Ganti") }
                }
            },
            dismissButton = { TextButton(onClick = { showImportConfirm = null }) { Text("Batal") } },
        )
    }
}

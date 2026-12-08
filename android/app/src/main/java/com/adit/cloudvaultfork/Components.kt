package com.adit.cloudvaultfork

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.Photo
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

private val thumbMemoryCache = mutableMapOf<String, Bitmap>()

@Composable
fun ItemThumbnail(item: VaultItem, store: VaultStore, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    var bitmap by remember(item.id, item.thumbnailName) {
        mutableStateOf(thumbMemoryCache[item.id])
    }
    LaunchedEffect(item.id, item.thumbnailName, item.thumbnailFileId, item.localIdentifier) {
        if (bitmap != null) return@LaunchedEffect
        val loaded = withContext(Dispatchers.IO) { loadThumbnailBitmap(context, store, item) }
        if (loaded != null) {
            thumbMemoryCache[item.id] = loaded
            bitmap = loaded
        }
    }
    Box(modifier = modifier.clip(RoundedCornerShape(8.dp)).background(MaterialTheme.colorScheme.surfaceVariant), contentAlignment = Alignment.Center) {
        val bmp = bitmap
        if (bmp != null) {
            Image(bitmap = bmp.asImageBitmap(), contentDescription = item.fileName, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        } else if (item.thumbnailName != null) {
            val file = File(store.localFiles.thumbsDir, item.thumbnailName!!)
            if (file.exists()) {
                AsyncImage(model = file, contentDescription = item.fileName, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            } else {
                KindIcon(item.kind)
            }
        } else {
            KindIcon(item.kind)
        }
    }
}

@Composable
private fun KindIcon(kind: ItemKind) {
    Icon(
        imageVector = when (kind) {
            ItemKind.photo -> Icons.Filled.Photo
            ItemKind.video -> Icons.Filled.Movie
            ItemKind.file -> Icons.Filled.Description
        },
        contentDescription = null,
        tint = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.size(28.dp),
    )
}

private fun loadThumbnailBitmap(context: Context, store: VaultStore, item: VaultItem): Bitmap? {
    // 1. Thumbnail lokal yang tersimpan.
    item.thumbnailName?.let { name ->
        val file = File(store.localFiles.thumbsDir, name)
        if (file.exists()) {
            BitmapFactory.decodeFile(file.absolutePath)?.let { return ThumbnailMaker.downscale(it, 600) }
        }
    }
    // 2. Aset galeri perangkat (thumbnail dari MediaStore / frame video).
    item.localIdentifier?.let { localId ->
        val uri = MediaStoreHelper.assetUri(localId)
        if (uri != null) {
            try {
                if (item.kind == ItemKind.video) {
                    val retriever = MediaMetadataRetriever()
                    try {
                        retriever.setDataSource(context, uri)
                        val frame = retriever.getFrameAtTime(500_000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                        if (frame != null) return ThumbnailMaker.downscale(frame, 600)
                    } finally {
                        try { retriever.release() } catch (_: Exception) { }
                    }
                } else {
                    context.contentResolver.openInputStream(uri)?.use { input ->
                        val opts = BitmapFactory.Options().apply { inSampleSize = 4 }
                        BitmapFactory.decodeStream(input, null, opts)?.let { return ThumbnailMaker.downscale(it, 600) }
                    }
                }
            } catch (_: Exception) { }
        }
    }
    // 3. Fallback thumbnail Telegram.
    val thumbId = item.thumbnailFileId
    val api = store.apiFor(item.botId)
    if (thumbId != null && api != null) {
        return try {
            val dest = File(store.localFiles.thumbsDir, "${item.id}.jpg")
            val tracker = ProgressTracker()
            api.downloadFile(thumbId, dest, { _, _ -> }, tracker)
            BitmapFactory.decodeFile(dest.absolutePath)?.let { ThumbnailMaker.downscale(it, 600) }
        } catch (_: Exception) { null }
    }
    return null
}

fun thumbnailFileFor(store: VaultStore, item: VaultItem): File? {
    item.thumbnailName?.let { name ->
        val file = File(store.localFiles.thumbsDir, name)
        if (file.exists()) return file
    }
    return null
}

fun openUriForItem(context: Context, store: VaultStore, item: VaultItem): Uri? {
    val file = store.downloadedFileFor(item) ?: return null
    return androidx.core.content.FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
}

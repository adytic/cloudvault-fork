package com.adit.cloudvaultfork

import android.content.Context
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import kotlinx.coroutines.delay
import java.util.concurrent.TimeUnit

/**
 * Tugas background upload otomatis. Android tidak menjamin waktu eksekusi
 * real-time; antrean dilanjutkan saat WorkManager memberi waktu, atau saat
 * app dibuka.
 */
class UploadWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val store = VaultStore(applicationContext)
        if (!store.isConnected || !store.autoEnabled) return Result.success()
        if (store.wifiOnly && !store.wifiAllowed()) return Result.success()
        store.scanPhotoLibrary()
        store.engine.processQueue()
        // Beri waktu antrean berjalan selama worker hidup (maksimal ~10 menit).
        repeat(40) {
            delay(15_000)
            val remaining = store.items.value.count {
                it.status == ItemStatus.waiting || it.status == ItemStatus.uploading
            }
            if (remaining == 0) return Result.success()
        }
        return Result.success()
    }

    companion object {
        private const val WORK_NAME = "cloudvault-auto-upload"

        fun schedule(context: Context, wifiOnly: Boolean) {
            val constraints = Constraints.Builder()
                .setRequiredNetworkType(if (wifiOnly) NetworkType.UNMETERED else NetworkType.CONNECTED)
                .build()
            val request = PeriodicWorkRequestBuilder<UploadWorker>(15, TimeUnit.MINUTES)
                .setConstraints(constraints)
                .build()
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(
                WORK_NAME, ExistingPeriodicWorkPolicy.UPDATE, request
            )
        }

        fun cancel(context: Context) {
            WorkManager.getInstance(context).cancelUniqueWork(WORK_NAME)
        }
    }
}

package com.adit.cloudvaultfork

import android.hardware.biometrics.BiometricPrompt
import android.os.Bundle
import android.os.CancellationSignal
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.SwapVert
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch

enum class Tab(val label: String, val icon: ImageVector) {
    Gallery("Galeri", Icons.Filled.PhotoLibrary),
    Files("File", Icons.Filled.Folder),
    Transfer("Transfer", Icons.Filled.SwapVert),
    Settings("Pengaturan", Icons.Filled.Settings),
}

class MainActivity : ComponentActivity() {
    private lateinit var store: VaultStore
    private var unlocked by mutableStateOf(false)
    private var lockChecked by mutableStateOf(false)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        store = VaultStore(applicationContext)
        lifecycleScope.launch {
            store.importShareInbox()
            if (store.isConnected) {
                store.refreshChannelInfo()
                if (store.autoEnabled) store.scanPhotoLibrary()
                store.engine.processQueue()
            }
        }
        setContent {
            MaterialTheme {
                val needsLock = store.appLockEnabled
                if (needsLock && !unlocked) {
                    LockScreen(
                        onUnlocked = { unlocked = true },
                        onAuth = { authenticate() },
                    )
                } else {
                    AppScaffold(store)
                }
                LaunchedEffect(needsLock) {
                    if (needsLock && !lockChecked) {
                        lockChecked = true
                        authenticate()
                    }
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        if (store.appLockEnabled) {
            // Kunci lagi setiap kembali dari background.
            unlocked = false
            lockChecked = false
            window.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    override fun onPause() {
        super.onPause()
        if (store.appLockEnabled) {
            window.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    private fun authenticate() {
        val prompt = BiometricPrompt.Builder(this)
            .setTitle("Buka CloudVault Fork")
            .setSubtitle("Gunakan biometrik atau kode sandi perangkat")
            .setAllowedAuthenticators(
                android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG or
                    android.hardware.biometrics.BiometricManager.Authenticators.DEVICE_CREDENTIAL
            )
            .build()
        prompt.authenticate(
            CancellationSignal(),
            mainExecutor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                    unlocked = true
                    window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                }
                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    // Tetap di layar kunci; user bisa mencoba lagi.
                }
            },
        )
    }
}

@Composable
private fun LockScreen(onUnlocked: () -> Unit, onAuth: () -> Unit) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(32.dp)) {
            Text("CloudVault Fork", style = MaterialTheme.typography.headlineSmall)
            Spacer(Modifier.height(8.dp))
            Text("App terkunci. Buka dengan biometrik atau kode sandi perangkat.")
            Spacer(Modifier.height(16.dp))
            Button(onClick = onAuth) { Text("Buka") }
        }
    }
}

@Composable
fun AppScaffold(store: VaultStore) {
    var tab by remember { mutableStateOf(Tab.Gallery) }
    val snackbarHostState = remember { SnackbarHostState() }
    val statusMessage by store.statusMessage.collectAsState()
    LaunchedEffect(statusMessage) {
        statusMessage?.let {
            snackbarHostState.showSnackbar(it)
            store.setStatusMessage(null)
        }
    }
    val context = LocalContext.current
    // Impor share inbox setiap kembali ke tab mana pun (foreground).
    LaunchedEffect(tab) {
        store.importShareInbox()
    }
    Scaffold(
        snackbarHost = { SnackbarHost(snackbarHostState) },
        bottomBar = {
            NavigationBar {
                val queueCount by store.items.collectAsState()
                val badgeCount = queueCount.count { it.status in listOf(ItemStatus.waiting, ItemStatus.uploading, ItemStatus.paused, ItemStatus.failed) }
                Tab.entries.forEach { entry ->
                    NavigationBarItem(
                        selected = tab == entry,
                        onClick = { tab = entry },
                        icon = {
                            androidx.compose.foundation.layout.Box {
                                Icon(entry.icon, contentDescription = entry.label)
                                if (entry == Tab.Transfer && badgeCount > 0) {
                                    androidx.compose.foundation.layout.Box(
                                        Modifier
                                            .align(Alignment.TopEnd)
                                            .padding(start = 12.dp)
                                    ) {
                                        androidx.compose.material3.Badge { Text(if (badgeCount > 999) "999+" else "$badgeCount") }
                                    }
                                }
                            }
                        },
                        label = { Text(entry.label) },
                    )
                }
            }
        },
    ) { padding ->
        Box(Modifier.padding(padding)) {
            if (!store.isConnected) {
                SetupScreen(store)
            } else {
                when (tab) {
                    Tab.Gallery -> GalleryScreen(store) { tab = Tab.Transfer }
                    Tab.Files -> FilesScreen(store)
                    Tab.Transfer -> TransferScreen(store)
                    Tab.Settings -> SettingsScreen(store)
                }
            }
        }
    }
}

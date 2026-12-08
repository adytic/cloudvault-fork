package com.adit.cloudvaultfork

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Token bot disimpan terenkripsi AES/GCM dengan kunci di AndroidKeyStore.
 * Tidak ada token di SharedPreferences polos, log, atau indeks.
 */
class SecureStore(context: Context) {
    private val prefs: SharedPreferences =
        context.getSharedPreferences("cloudvault_secure", Context.MODE_PRIVATE)
    private val settings: SharedPreferences =
        context.getSharedPreferences("cloudvault_settings", Context.MODE_PRIVATE)

    private fun masterKey(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        ks.getKey(KEY_ALIAS, null)?.let { return it as SecretKey }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setUserAuthenticationRequired(false)
                .setRandomizedEncryptionRequired(true)
                .build()
        )
        return generator.generateKey()
    }

    fun saveToken(account: String, token: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, masterKey())
        val encrypted = cipher.doFinal(token.toByteArray(Charsets.UTF_8))
        val combined = cipher.iv + encrypted
        prefs.edit().putString("token_$account", Base64.encodeToString(combined, Base64.NO_WRAP)).apply()
    }

    fun loadToken(account: String): String? {
        val encoded = prefs.getString("token_$account", null) ?: return null
        return try {
            val combined = Base64.decode(encoded, Base64.NO_WRAP)
            val iv = combined.copyOfRange(0, 12)
            val data = combined.copyOfRange(12, combined.size)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, masterKey(), GCMParameterSpec(128, iv))
            String(cipher.doFinal(data), Charsets.UTF_8)
        } catch (_: Exception) { null }
    }

    fun deleteToken(account: String) {
        prefs.edit().remove("token_$account").apply()
    }

    fun allTokens(): List<String> {
        return prefs.all.keys.filter { it.startsWith("token_") }
            .mapNotNull { loadToken(it.removePrefix("token_")) }
    }

    // Pengaturan biasa (bukan rahasia).
    fun getBoolean(key: String, default: Boolean): Boolean = settings.getBoolean(key, default)
    fun setBoolean(key: String, value: Boolean) = settings.edit().putBoolean(key, value).apply()
    fun getString(key: String, default: String = ""): String = settings.getString(key, default) ?: default
    fun setString(key: String, value: String) = settings.edit().putString(key, value).apply()
    fun getInt(key: String, default: Int): Int = settings.getInt(key, default)
    fun setInt(key: String, value: Int) = settings.edit().putInt(key, value).apply()
    fun getLong(key: String, default: Long): Long = settings.getLong(key, default)
    fun setLong(key: String, value: Long) = settings.edit().putLong(key, value).apply()
    fun getStringSet(key: String): Set<String> = settings.getStringSet(key, emptySet()) ?: emptySet()
    fun setStringSet(key: String, value: Set<String>) = settings.edit().putStringSet(key, value).apply()
    fun remove(key: String) = settings.edit().remove(key).apply()
    fun clearAll() {
        settings.edit().clear().apply()
        prefs.edit().clear().apply()
    }

    companion object {
        private const val KEY_ALIAS = "cloudvault_master_key"
        fun accountName(botId: String?, isPrimary: Boolean): String =
            if (isPrimary || botId == null) "botToken" else "botToken-$botId"
    }
}

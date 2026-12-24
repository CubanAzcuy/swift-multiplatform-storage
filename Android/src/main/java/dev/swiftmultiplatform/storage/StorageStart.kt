package dev.swiftmultiplatform.storage

import android.content.ContentProvider
import android.content.ContentValues
import android.net.Uri

/** Gives Swift the app's folders once, before any activity. Android makes providers first; this one holds no data. */
class StorageStart : ContentProvider() {
    override fun onCreate(): Boolean {
        val c = context ?: return false
        try {
            System.loadLibrary("ComposeApp")
            val database = c.getDatabasePath("database").parentFile!!
            Vault.start(c.filesDir.path, c.cacheDir.path, c.noBackupFilesDir.path, database.path)
        } catch (_: UnsatisfiedLinkError) {
            // This app's Swift code doesn't link SwiftMultiplatformStorage.
        }
        return true
    }
    override fun query(uri: Uri, projection: Array<out String>?, selection: String?, selectionArgs: Array<out String>?, sortOrder: String?) = null
    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?) = 0
}

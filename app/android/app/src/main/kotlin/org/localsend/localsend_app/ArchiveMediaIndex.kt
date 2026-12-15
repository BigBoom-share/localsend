package org.localsend.localsend_app

import android.annotation.TargetApi
import android.content.ContentResolver
import android.content.ContentUris
import android.content.Context
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.provider.MediaStore.MediaColumns
import java.util.Locale

internal fun validateArchiveSourcePath(path: String): String {
    val components = path.split('/')
    require(components.all { part -> part.isNotBlank() && !part.startsWith('.') && part.none { it == '\\' || it.isISOControl() } }) {
        "Choose a visible folder in internal storage."
    }
    val androidDirectory = components.getOrNull(1)?.lowercase(Locale.ROOT)
    require(!components.first().equals("Android", ignoreCase = true) || androidDirectory !in setOf("data", "obb")) {
        "The selected folder is managed by Android."
    }
    return path
}

private fun matchesArchiveDirectory(path: String, directory: String): Boolean = path == directory || path.startsWith("$directory/")

private fun archiveDirectoryGlob(path: String): String = path.replace("[", "[[]").replace("*", "[*]").replace("?", "[?]") + "/*"

@TargetApi(Build.VERSION_CODES.R)
internal fun readArchiveMedia(
    context: Context,
    roots: List<String>,
    excludedDirectories: List<String>,
    version: String?,
    generation: Long?,
): Map<String, Any> {
    val selectedRoots = roots.map(::validateArchiveSourcePath).distinct()
    require(selectedRoots.isNotEmpty()) { "Choose at least one archive directory." }
    val excluded = excludedDirectories.map { it.replace('\\', '/').trim().trim('/').lowercase(Locale.ROOT) }
        .filter { it.isNotEmpty() }

    val volume = MediaStore.VOLUME_EXTERNAL_PRIMARY
    val currentVersion = MediaStore.getVersion(context, volume)
    // Bound the scan before querying either table. A file published or moved later
    // will be picked up by the next scan, even when this one contains no files.
    val upperGeneration = MediaStore.getGeneration(context, volume)
    val previousGeneration = generation?.takeIf { version == currentVersion && it in 0L..upperGeneration }
    // GLOB matches the exact case of the selected folder. In particular, `%` and
    // `_` in a folder name must not become wildcards as they would with LIKE.
    val rootFilter = selectedRoots.joinToString(" OR ") { "${MediaColumns.RELATIVE_PATH} GLOB ?" }
    val selectionParts = mutableListOf(
        "($rootFilter)",
        "${MediaColumns.IS_PENDING} = 0",
        "${MediaColumns.IS_TRASHED} = 0",
        "${MediaColumns.GENERATION_ADDED} <= ?",
        "${MediaColumns.GENERATION_MODIFIED} <= ?",
    )
    val selectionArgs = selectedRoots.map(::archiveDirectoryGlob).toMutableList()
    selectionArgs.add(upperGeneration.toString())
    selectionArgs.add(upperGeneration.toString())
    if (previousGeneration != null) {
        selectionParts.add("(${MediaColumns.GENERATION_ADDED} > ? OR ${MediaColumns.GENERATION_MODIFIED} > ?)")
        selectionArgs.add(previousGeneration.toString())
        selectionArgs.add(previousGeneration.toString())
    }

    val selection = selectionParts.joinToString(" AND ")
    val arguments = selectionArgs.toTypedArray()
    val files = mutableListOf<Map<String, Any?>>()
    val collections = listOf(MediaStore.Images.Media.getContentUri(volume), MediaStore.Video.Media.getContentUri(volume))
    for (collection in collections) {
        context.contentResolver.appendArchiveMedia(collection, selection, arguments, selectedRoots, excluded, files)
    }
    check(MediaStore.getVersion(context, volume) == currentVersion) { "The media index changed. Scan again before archiving." }
    return mapOf(
        "version" to currentVersion,
        "generation" to upperGeneration,
        "fullScan" to (previousGeneration == null),
        "files" to files,
    )
}

private fun ContentResolver.appendArchiveMedia(
    collection: Uri,
    selection: String,
    selectionArgs: Array<String>,
    roots: List<String>,
    excludedDirectories: List<String>,
    files: MutableList<Map<String, Any?>>,
) {
    val columns = arrayOf(
        MediaColumns._ID,
        MediaColumns.DISPLAY_NAME,
        MediaColumns.RELATIVE_PATH,
        MediaColumns.SIZE,
        MediaColumns.DATE_MODIFIED,
        MediaColumns.MIME_TYPE,
    )
    val cursor = checkNotNull(query(collection, columns, selection, selectionArgs, null)) { "The media index returned no result." }
    cursor.use {
        val idColumn = it.getColumnIndexOrThrow(MediaColumns._ID)
        val nameColumn = it.getColumnIndexOrThrow(MediaColumns.DISPLAY_NAME)
        val directoryColumn = it.getColumnIndexOrThrow(MediaColumns.RELATIVE_PATH)
        val sizeColumn = it.getColumnIndexOrThrow(MediaColumns.SIZE)
        val modifiedColumn = it.getColumnIndexOrThrow(MediaColumns.DATE_MODIFIED)
        val mimeTypeColumn = it.getColumnIndexOrThrow(MediaColumns.MIME_TYPE)

        while (it.moveToNext()) {
            val relativeDirectory = it.getString(directoryColumn).orEmpty().trimEnd('/')
            if (roots.none { root -> matchesArchiveDirectory(relativeDirectory, root) }) {
                continue
            }
            val directoryKey = relativeDirectory.lowercase(Locale.ROOT)
            if (relativeDirectory.split('/').any { name -> name.startsWith('.') } ||
                excludedDirectories.any { excluded -> matchesArchiveDirectory(directoryKey, excluded) }
            ) {
                continue
            }

            val name = it.getString(nameColumn)
            check(!name.isNullOrBlank() && '/' !in name && '\\' !in name) { "A media entry has an invalid filename." }
            if (name.startsWith('.')) {
                continue
            }
            check(!it.isNull(sizeColumn)) { "The media index is missing a file size." }
            val size = it.getLong(sizeColumn)
            check(size >= 0L) { "The media index returned an invalid file size." }
            val uri = ContentUris.withAppendedId(collection, it.getLong(idColumn))
            files.add(mapOf(
                "relativePath" to "$relativeDirectory/$name",
                "uri" to MediaStore.setRequireOriginal(uri).toString(),
                "size" to size,
                "modifiedSeconds" to it.getLong(modifiedColumn).takeIf { seconds -> seconds > 0L },
                "mimeType" to it.getString(mimeTypeColumn),
            ))
        }
    }
}

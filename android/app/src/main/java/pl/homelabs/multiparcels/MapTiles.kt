package pl.homelabs.multiparcels

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.SystemClock
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext

// Only fetch visible tiles. See https://operations.osmfoundation.org/policies/tiles/
private const val TILE_SERVER = "https://tile.openstreetmap.org"
private const val MAX_TILE_BYTES = 256 * 1024
private const val WEEK = 7L * 24 * 60 * 60 * 1000
private val requests = Semaphore(3)
private val tileLocks = Array(64) { Mutex() }
private val retryAt = AtomicLong()

internal fun mapTileKey(zoom: Int, x: Int, y: Int): String? {
    if (zoom !in 0..19 || x !in 0 until (1 shl zoom) || y !in 0 until (1 shl zoom)) return null
    return "$zoom/$x/$y.png"
}

internal fun tileFreshUntil(now: Long, control: String?, expires: Long, age: Long): Long? {
    val directives = control.orEmpty().lowercase().split(',').map { it.trim() }
    if ("no-store" in directives) return null
    if ("no-cache" in directives) return now
    val seconds = directives.firstOrNull { it.startsWith("max-age=") }
        ?.substringAfter('=')?.trim('"')?.toLongOrNull()
    if (seconds != null) return now + (seconds.coerceIn(0, Int.MAX_VALUE.toLong()) - age.coerceAtLeast(0))
        .coerceAtLeast(0) * 1000
    return if (expires > 0) expires else now + WEEK
}

private class Tile(val until: Long, val etag: String, val modified: String, val bytes: ByteArray) {
    fun decode(): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth != 256 || bounds.outHeight != 256 || bounds.outMimeType != "image/png") return null
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
    }
}

// Keep map data in the app's private, non-backed-up cache. Avoid a process-wide
// HTTP cache that could also persist authenticated responses from carriers.
private fun tileDirectory(context: Context) = File(context.cacheDir, "osm")

internal fun clearMapTiles(context: Context) { tileDirectory(context).deleteRecursively() }

private fun readTile(file: File): Tile? = try {
    DataInputStream(file.inputStream().buffered()).use { input ->
        val until = input.readLong()
        val tag = input.readUTF()
        val modified = input.readUTF()
        val size = input.readInt()
        if (size !in 1..MAX_TILE_BYTES) return null
        Tile(until, tag, modified, ByteArray(size).also { input.readFully(it) })
    }
} catch (_: IOException) { null }

@Synchronized private fun saveTile(file: File, tile: Tile) {
    try {
        val dir = file.parentFile ?: return
        dir.mkdirs()
        val temp = File(dir, "pending")
        DataOutputStream(temp.outputStream().buffered()).use {
            it.writeLong(tile.until)
            it.writeUTF(tile.etag)
            it.writeUTF(tile.modified)
            it.writeInt(tile.bytes.size)
            it.write(tile.bytes)
        }
        if (!temp.renameTo(file)) return
        val files = dir.listFiles() ?: return
        if (files.size > 256) files.sortedBy { it.lastModified() }.take(32).forEach { it.delete() }
    } catch (_: IOException) { /* Low storage should not prevent displaying a tile. */ }
}

private fun HttpURLConnection.readPng(): ByteArray {
    if (contentLength > MAX_TILE_BYTES) throw IOException("Oversized tile")
    val output = ByteArrayOutputStream()
    inputStream.use { input ->
        val buffer = ByteArray(8192)
        while (true) {
            val n = input.read(buffer)
            if (n == -1) break
            if (output.size() + n > MAX_TILE_BYTES) throw IOException("Oversized tile")
            output.write(buffer, 0, n)
        }
    }
    return output.toByteArray()
}

private fun fetchTile(key: String, cached: Tile?): Tile {
    val http = URL("$TILE_SERVER/$key").openConnection() as HttpURLConnection
    try {
        http.instanceFollowRedirects = false
        http.connectTimeout = 4000
        http.readTimeout = 5000
        http.setRequestProperty("User-Agent", "MultiParcels/${BuildConfig.VERSION_NAME} (Android; hello@home-labs.pl)")
        cached?.etag?.takeIf { it.isNotBlank() }?.let { http.setRequestProperty("If-None-Match", it) }
        cached?.modified?.takeIf { it.isNotBlank() }?.let { http.setRequestProperty("If-Modified-Since", it) }
        val unchanged = http.responseCode == HttpURLConnection.HTTP_NOT_MODIFIED && cached != null
        if (!unchanged && http.responseCode != HttpURLConnection.HTTP_OK) {
            val seconds = http.getHeaderFieldInt("Retry-After", -1)
            val duration = if (seconds >= 0) seconds * 1000L
                else http.getHeaderFieldDate("Retry-After", 0) - System.currentTimeMillis()
            val minimum = if (http.responseCode in listOf(403, 429, 503)) 60_000L else 2_000L
            retryAt.updateAndGet { maxOf(it, SystemClock.elapsedRealtime() + maxOf(minimum, duration)) }
            throw IOException("Map tile unavailable")
        }
        val expiry = tileFreshUntil(System.currentTimeMillis(), http.getHeaderField("Cache-Control"),
            http.expiration, http.getHeaderFieldInt("Age", 0).toLong())
        val tag = http.getHeaderField("ETag") ?: if (unchanged) cached?.etag else null
        val modified = http.getHeaderField("Last-Modified") ?: if (unchanged) cached?.modified else null
        return Tile(expiry ?: 0L, tag.orEmpty(), modified.orEmpty(), if (unchanged) cached!!.bytes else http.readPng())
    } finally { http.disconnect() }
}

internal suspend fun loadMapTile(context: Context, zoom: Int, x: Int, y: Int): Bitmap? {
    val key = mapTileKey(zoom, x, y) ?: return null
    return withContext(Dispatchers.IO) {
        tileLocks[key.hashCode() and tileLocks.lastIndex].withLock {
            val file = File(tileDirectory(context), key.replace('/', '-'))
            val cached = readTile(file)
            val fallback = cached?.decode()
            if (fallback != null && cached.until > System.currentTimeMillis()) return@withLock fallback
            requests.withPermit {
                if (SystemClock.elapsedRealtime() < retryAt.get()) return@withPermit fallback
                try {
                    val tile = runInterruptible { fetchTile(key, cached.takeIf { fallback != null }) }
                    ensureActive()
                    val image = if (tile.bytes === cached?.bytes) fallback else tile.decode()
                    if (image == null) throw IOException("Invalid tile")
                    if (tile.until == 0L) file.delete() else saveTile(file, tile)
                    image
                } catch (_: IOException) {
                    ensureActive()
                    retryAt.updateAndGet { maxOf(it, SystemClock.elapsedRealtime() + 2_000) }
                    fallback
                }
            }
        }
    }
}

package pl.homelabs.multiparcels

import org.junit.Assert.*
import org.junit.Test

class MapTilesTest {
    @Test fun onlyValidTileCoordinatesHaveARequestPath() {
        assertEquals("0/0/0.png", mapTileKey(0, 0, 0))
        assertEquals("19/524287/524287.png", mapTileKey(19, 524287, 524287))
        assertNull(mapTileKey(-1, 0, 0))
        assertNull(mapTileKey(20, 0, 0))
        assertNull(mapTileKey(8, 256, 11))
        assertNull(mapTileKey(8, 12, -1))
    }

    @Test fun cacheHonoursTheOriginTtlAndCdnAge() {
        val now = 1_000_000L
        assertEquals(now + 55_000, tileFreshUntil(now, "public, MAX-AGE=60", now + 30_000, 5))
        assertEquals(now, tileFreshUntil(now, "max-age=60", 0, 61))
        assertEquals(now + 60_000, tileFreshUntil(now, null, now + 60_000, 0))
        assertEquals(now + 604_800_000L, tileFreshUntil(now, null, 0, 0))
    }

    @Test fun restrictedResponsesAreNotReusedAsFreshTiles() {
        assertNull(tileFreshUntil(10, "no-store, max-age=60", 0, 0))
        assertEquals(10L, tileFreshUntil(10, "public, no-cache", 0, 0))
    }
}

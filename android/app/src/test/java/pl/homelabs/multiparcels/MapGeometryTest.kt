package pl.homelabs.multiparcels

import org.junit.Assert.*
import org.junit.Test

class MapGeometryTest {
    private val warsaw = MapGeometry(52.2318, 21.0060, 15.75)

    @Test fun tapSelectsThePointUnderTheFingerAndDraggingMovesTheOtherWay() {
        val tap = warsaw.tap(65.0, -70.0)
        val drag = warsaw.transform(0.0, 0.0, -65.0, 70.0, 1.0)
        assertTrue(tap.longitude > warsaw.longitude && tap.latitude > warsaw.latitude)
        assertEquals(tap, drag)
        val country = MapGeometry(52.07, 19.48, 5.5)
        assertTrue(country.tap(0.0, 0.0).zoom >= MapGeometry.PLACEMENT_ZOOM)
    }

    @Test fun pinchKeepsTheGeographicPointUnderTheMovingCentroid() {
        val before = warsaw.tap(60.0, -50.0)
        val moved = warsaw.transform(60.0, -50.0, 10.0, -5.0, 2.0)
        val after = moved.tap(70.0, -55.0)
        assertEquals(warsaw.zoom + 1, moved.zoom, 1e-10)
        assertEquals(before.latitude, after.latitude, 1e-9)
        assertEquals(before.longitude, after.longitude, 1e-9)
    }

    @Test fun reminderRadiusFitsTheViewportAndAccountsForLatitude() {
        for (lat in listOf(49.0, 52.0, 55.0)) {
            for (radius in listOf(100, 500, 2000)) {
                val camera = MapGeometry(lat, 20.0, MapGeometry.zoomForRadius(lat, radius))
                assertEquals(maxOf(700.0, radius * 5.0), camera.metresPerDp * 280, 1e-6)
            }
        }
    }

    @Test fun onlyVisibleTilesAreRequestedWithNoGapsAtFractionalZoom() {
        val exact = MapGeometry(0.0, 0.0, 3.0).visibleTiles(512, 512, 1.0)
        assertEquals(4, exact.size)
        val tiles = warsaw.visibleTiles(1137, 776, 2.625)
        val pixels = tiles.sumOf {
            val w = minOf(it.right, 1137) - maxOf(it.left, 0)
            val h = minOf(it.bottom, 776) - maxOf(it.top, 0)
            assertTrue(w > 0 && h > 0)
            w * h
        }
        assertEquals(1137 * 776, pixels)
        assertTrue(warsaw.visibleTiles(0, 100, 1.0).isEmpty())
    }

    @Test fun wrapsAtTheDateLineAndNeverRequestsTilesOutsideMercator() {
        val east = MapGeometry(0.0, 179.99999, 19.0)
        val columns = east.visibleTiles(256, 200, 1.0).map { it.tile.x }.toSet()
        assertEquals(setOf(0, (1 shl 19) - 1), columns)
        assertTrue(east.tap(15.0, 0.0).longitude < 0.0)
        val north = MapGeometry(90.0, 10.0, 4.0)
        assertTrue(north.visibleTiles(800, 700, 1.0).all { it.tile.y in 0 until 16 })
        assertEquals(MapGeometry.MAX_LATITUDE, north.tap(0.0, -1500.0).latitude, 1e-8)
    }
}

package pl.homelabs.multiparcels

import kotlin.math.abs
import org.junit.Assert.*
import org.junit.Test

class RouteGeometryTest {
    private val gdansk = RoutePoint(54.35, 18.64)

    @Test fun oneStopOrRepeatedScansShowTheNeighbourhood() {
        val camera = fitRoute(listOf(gdansk), 320.0, 220.0)
        assertEquals(camera, fitRoute(listOf(gdansk, gdansk), 320.0, 220.0))
        assertEquals(gdansk.latitude, camera.latitude, 1e-8)
        assertEquals(gdansk.longitude, camera.longitude, 1e-8)
        assertTrue(camera.metresPerDp * 220 in 4400.0..4500.0)
    }

    @Test fun routeIncludesIntermediateStopsAndKeepsClearOfMapControls() {
        val points = listOf(RoutePoint(52.23, 21.01), RoutePoint(50.06, 19.94), RoutePoint(51.11, 17.04), gdansk)
        for (width in listOf(284.0, 640.0)) {
            val camera = fitRoute(points, width, 220.0)
            for (point in points) {
                val (dx, dy) = camera.offsetFor(point)
                assertTrue(abs(dx) <= width / 2 - 72.0 + 1e-6)
                assertTrue(abs(dy) <= 110.0 - 42.0 + 1e-6)
                val back = camera.tap(dx, dy)
                assertEquals(point.latitude, back.latitude, 1e-8)
                assertEquals(point.longitude, back.longitude, 1e-8)
            }
        }
    }

    @Test fun dateLineCrossingUsesNeighbouringTilesOnBothSides() {
        val west = RoutePoint(11.0, 179.99)
        val east = RoutePoint(11.0, -179.99)
        val camera = fitRoute(listOf(east, west), 320.0, 220.0)
        assertEquals(180.0, abs(camera.longitude), 1e-8)
        assertTrue(camera.zoom > 11.0)
        assertTrue(camera.offsetFor(west).first in -88.0..-1.0)
        assertTrue(camera.offsetFor(east).first in 1.0..88.0)
        val columns = camera.visibleTiles(320, 220, 1.0).map { it.tile.x }
        assertTrue(0 in columns && ((1 shl camera.zoom.toInt()) - 1) in columns)
    }

    @Test fun intercontinentalRoutesCanZoomOutFurtherThanThePlacePicker() {
        val points = listOf(RoutePoint(35.68, 139.65), RoutePoint(37.77, -122.42))
        val camera = fitRoute(points, 320.0, 220.0)
        assertTrue(camera.zoom < MapGeometry.MIN_ZOOM)
        assertTrue(points.all { abs(camera.offsetFor(it).first) <= 88.0001 })
        val moved = camera.transform(0.0, 0.0, 8.0, 14.0, 1.0, MapGeometry.WORLD_ZOOM)
        assertEquals(camera.zoom, moved.zoom, 1e-8)
        assertEquals(camera.offsetFor(points[0]).first + 8.0, moved.offsetFor(points[0]).first, 1e-8)
        assertEquals(MapGeometry.MIN_ZOOM, camera.transform(0.0, 0.0, 0.0, 0.0, 1.0).zoom, 1e-8)
    }

    @Test fun polesAndUnmeasuredCardsHaveFiniteCameras() {
        val points = listOf(RoutePoint(90.0, 0.0), RoutePoint(-90.0, 0.0))
        val camera = fitRoute(points, 0.0, 0.0)
        assertEquals(MapGeometry.WORLD_ZOOM, camera.zoom, 1e-8)
        assertTrue(points.all { camera.offsetFor(it).second.isFinite() })
        assertTrue(camera.visibleTiles(320, 220, 1.0).all { it.tile == MapTile(0, 0, 0) })
    }
}

package pl.homelabs.multiparcels

import kotlin.math.*

internal data class MapTile(val zoom: Int, val x: Int, val y: Int)
internal data class VisibleTile(val tile: MapTile, val left: Int, val top: Int, val right: Int, val bottom: Int)

/** Web Mercator camera. Gesture offsets are in dp relative to the pin at the viewport center. */
internal data class MapGeometry(val latitude: Double, val longitude: Double, val zoom: Double) {
    companion object {
        const val WORLD_ZOOM = 0.0
        const val MIN_ZOOM = 3.0
        const val MAX_ZOOM = 19.0
        const val PLACEMENT_ZOOM = 11.0
        const val MAX_LATITUDE = 85.0511287798066
        const val TILE_DP = 256.0
        private const val EARTH_METRES = 40075016.68557849

        private fun circumference(latitude: Double): Double =
            EARTH_METRES * cos(Math.toRadians(latitude.coerceIn(-MAX_LATITUDE, MAX_LATITUDE)))

        fun projectX(longitude: Double) = (longitude + 180.0) / 360.0
        fun projectY(latitude: Double) =
            (1 - asinh(tan(Math.toRadians(latitude.coerceIn(-MAX_LATITUDE, MAX_LATITUDE)))) / PI) / 2

        fun centered(x: Double, y: Double, newZoom: Double): MapGeometry {
            val lat = Math.toDegrees(atan(sinh(PI * (1 - 2 * y.coerceIn(0.0, 1.0)))))
            val lon = (x - floor(x)) * 360 - 180
            return MapGeometry(lat, lon, newZoom)
        }

        fun zoomForRadius(latitude: Double, radius: Int, viewportDp: Double = 280.0): Double {
            val span = max(700.0, radius * 5.0)
            return log2(circumference(latitude) * viewportDp / (span * TILE_DP))
                .coerceIn(PLACEMENT_ZOOM, MAX_ZOOM)
        }
    }

    val worldX = projectX(longitude)
    val worldY = projectY(latitude)
    val worldDp = TILE_DP * 2.0.pow(zoom)
    val metresPerDp = circumference(latitude) / worldDp

    fun tap(x: Double, y: Double): MapGeometry =
        centered(worldX + x / worldDp, worldY + y / worldDp, if (zoom < PLACEMENT_ZOOM) 13.0 else zoom)

    // Keep the map point under the previous finger centroid under the moving fingers.
    fun transform(
        focusX: Double, focusY: Double, panX: Double, panY: Double, scale: Double,
        minimumZoom: Double = MIN_ZOOM
    ): MapGeometry {
        val next = (zoom + log2(scale)).coerceIn(minimumZoom, MAX_ZOOM)
        val nextWorld = TILE_DP * 2.0.pow(next)
        return centered(
            worldX + focusX / worldDp - (focusX + panX) / nextWorld,
            worldY + focusY / worldDp - (focusY + panY) / nextWorld,
            next
        )
    }

    fun visibleTiles(width: Int, height: Int, density: Double, level: Int = floor(zoom).toInt()): List<VisibleTile> {
        if (width <= 0 || height <= 0) return emptyList()
        val count = 1 shl level
        val edge = worldDp * density / count
        val left = worldX * count - width / (2 * edge)
        val top = worldY * count - height / (2 * edge)
        val columns = floor(left).toInt() until ceil(left + width / edge).toInt()
        val rows = max(0, floor(top).toInt()) until min(count, ceil(top + height / edge).toInt())
        // Round shared edges once in screen space, avoiding hairlines at fractional zoom.
        return buildList {
            for (row in rows) for (column in columns) {
                val x0 = ((column - left) * edge).roundToInt()
                val y0 = ((row - top) * edge).roundToInt()
                val x1 = ((column + 1 - left) * edge).roundToInt()
                val y1 = ((row + 1 - top) * edge).roundToInt()
                if (x1 > 0 && y1 > 0 && x0 < width && y0 < height) {
                    add(VisibleTile(MapTile(level, Math.floorMod(column, count), row), x0, y0, x1, y1))
                }
            }
        }
    }
}

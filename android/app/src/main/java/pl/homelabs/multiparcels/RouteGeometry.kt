package pl.homelabs.multiparcels

import kotlin.math.*

internal data class RoutePoint(val latitude: Double, val longitude: Double) {
    val x = MapGeometry.projectX(longitude)
    val y = MapGeometry.projectY(latitude)
}

/** Project a stop onto the same wrapped world as the visible tiles. Offsets are in dp. */
internal fun MapGeometry.offsetFor(point: RoutePoint): Pair<Double, Double> {
    val dx = point.x - worldX
    return (dx - round(dx)) * worldDp to (point.y - worldY) * worldDp
}

internal fun fitRoute(points: List<RoutePoint>, widthDp: Double, heightDp: Double): MapGeometry {
    if (points.isEmpty()) return MapGeometry(52.07, 19.48, 5.0)

    // The complement of the largest gap around the globe is the shortest arc
    // containing all stops, even when the route crosses the date line.
    val xs = points.map { it.x }.sorted()
    var west = xs.first()
    var east = xs.last()
    var largestGap = west + 1 - east
    for (i in 1 until xs.size) {
        val gap = xs[i] - xs[i - 1]
        if (gap > largestGap) {
            largestGap = gap
            west = xs[i]
            east = xs[i - 1] + 1
        }
    }
    val north = points.minOf { it.y }
    val south = points.maxOf { it.y }
    val center = MapGeometry.centered((west + east) / 2, (north + south) / 2, MapGeometry.WORLD_ZOOM)

    // Match the iOS 1.6x framing and minimum neighbourhood span of 0.04°.
    // Leave room for the markers, attribution and zoom buttons on small cards.
    val minimumSpan = 0.04 / 360.0
    fun scale(dp: Double, extent: Double, margin: Double, minimum: Double): Double {
        val available = min(dp / 1.6, max(dp - 2 * margin, dp / 3))
        return dp / max(minimum, extent * dp / available)
    }
    val width = widthDp.takeIf { it.isFinite() && it > 0 } ?: 320.0
    val height = heightDp.takeIf { it.isFinite() && it > 0 } ?: 220.0
    val horizontal = scale(width, east - west, 72.0, minimumSpan)
    val vertical = scale(height, south - north, 42.0, minimumSpan / cos(Math.toRadians(center.latitude)))
    val zoom = log2(min(horizontal, vertical) / MapGeometry.TILE_DP)
    return center.copy(zoom = zoom.coerceIn(MapGeometry.WORLD_ZOOM, MapGeometry.MAX_ZOOM))
}

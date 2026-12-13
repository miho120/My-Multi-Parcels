package pl.homelabs.multiparcels

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.CenterFocusStrong
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import org.json.JSONObject

private data class RouteStop(val name: String, val point: RoutePoint, val role: String) {
    val coordinates get() = point.latitude.toString() + "," + point.longitude
    fun label() = when (role) {
        "origin" -> t("Miejsce nadania", "Sent from")
        "current" -> t("Położenie", "Position")
        "destination" -> t("Miejsce przeznaczenia", "Destination")
        else -> t("W drodze", "In transit")
    }
}

private fun List<RouteStop>.mapUrl(): String {
    val base = "https://www.google.com/maps"
    if (size == 1) return "$base/search/?api=1&query=" + first().coordinates
    val intermediate = drop(1).dropLast(1).take(3).joinToString("%7C") { it.coordinates }
    return "$base/dir/?api=1&origin=" + first().coordinates + "&destination=" + last().coordinates +
        if (intermediate.isEmpty()) "" else "&waypoints=" + intermediate
}

@Composable
internal fun RouteCard(route: List<JSONObject>, demo: Boolean, openMap: (String) -> Unit) {
    val stops = remember(route) {
        route.mapNotNull {
            val lat = it.optDouble("lat")
            val lon = it.optDouble("lon")
            if (lat !in -90.0..90.0 || lon !in -180.0..180.0 || (lat == 0.0 && lon == 0.0)) return@mapNotNull null
            RouteStop(it.optString("name"), RoutePoint(lat, lon), it.optString("role"))
        }
    }
    if (stops.isEmpty()) return
    val title = if (stops.size == 1) stops.first().label() else t("Trasa", "Route")
    val summary = stops.joinToString("\n") { it.label() + " · " + it.name }
    val caption = stops.joinToString(" → ") { it.name }
    Column(Modifier.fillMaxWidth().padding(top = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(title, Modifier.weight(1f).semantics { heading() },
                style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            if (!demo) TextButton(onClick = { openMap(stops.mapUrl()) },
                modifier = Modifier.testTag("externalRouteMap")) {
                Text("Google Maps")
                Spacer(Modifier.width(6.dp))
                Icon(Icons.AutoMirrored.Filled.OpenInNew, null, Modifier.size(16.dp))
            }
        }
        BoxWithConstraints(Modifier.fillMaxWidth().height(238.dp).clip(RoundedCornerShape(18.dp))) {
            val fit = remember(stops, maxWidth, maxHeight) {
                fitRoute(stops.map { it.point }, maxWidth.value.toDouble(), maxHeight.value.toDouble())
            }
            // Refreshes produce new JSON objects. Only a change to the actual route resets the camera.
            var camera by remember(stops, fit) { mutableStateOf(fit) }
            val diagramColor = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.11f)
            MapSurface(
                camera, onMove = { camera = it }, modifier = Modifier.fillMaxSize(),
                tag = "routeMap", minimumZoom = MapGeometry.WORLD_ZOOM,
                accessibility = Modifier.semantics { contentDescription = summary },
                offlineDiagram = demo
            ) {
                if (demo) {
                    val gap = 22.dp.toPx()
                    for (x in 0..(size.width / gap).toInt()) {
                        for (y in 0..(size.height / gap).toInt()) {
                            drawCircle(diagramColor, 1.dp.toPx(), Offset(gap * x, gap * y))
                        }
                    }
                }
                drawRoute(camera, stops)
            }
            if (!demo && camera != fit) {
                FilledTonalIconButton(onClick = { camera = fit },
                    modifier = Modifier.align(Alignment.TopEnd).padding(6.dp).testTag("routeMapReset")) {
                    Icon(Icons.Default.CenterFocusStrong, t("Pokaż", "Show") + " · " + title)
                }
            }
        }
        Text(caption, Modifier.clearAndSetSemantics {}, style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

private fun DrawScope.drawRoute(camera: MapGeometry, stops: List<RouteStop>) {
    val blue = Color(0xFF3D49B5)
    val points = stops.map {
        val (dx, dy) = camera.offsetFor(it.point)
        center + Offset((dx * density).toFloat(), (dy * density).toFloat())
    }
    val dash = PathEffect.dashPathEffect(floatArrayOf(5.dp.toPx(), 7.dp.toPx()))
    for (i in 1 until points.size) {
        val from = points[i - 1]
        val to = points[i]
        // A segment crossing the offscreen wrap boundary must not run through the middle of the map.
        if (kotlin.math.abs(to.x - from.x) > camera.worldDp * density / 2) continue
        val ahead = stops[i - 1].role == "current" && stops[i].role == "destination"
        val effect = if (ahead) dash else null
        drawLine(Color.White, from, to, 7.dp.toPx(), StrokeCap.Round, effect)
        drawLine(blue, from, to, 3.5.dp.toPx(), StrokeCap.Round, effect)
    }
    points.forEachIndexed { index, point ->
        when (stops[index].role) {
            "destination" -> drawMapPin(point, blue)
            "current" -> {
                drawCircle(blue.copy(alpha = 0.22f), 18.dp.toPx(), point)
                drawCircle(Color.White, 10.dp.toPx(), point)
                drawCircle(blue, 7.dp.toPx(), point)
            }
            else -> {
                val radius = if (stops[index].role == "origin") 7.dp else 5.dp
                drawCircle(Color.White, (radius + 2.dp).toPx(), point)
                drawCircle(blue, radius.toPx(), point)
                drawCircle(Color.White, (radius - 3.dp).toPx(), point)
            }
        }
    }
}

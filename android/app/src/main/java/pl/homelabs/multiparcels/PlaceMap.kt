package pl.homelabs.multiparcels

import android.content.Context
import android.graphics.Bitmap
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.BrokenImage
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.first
import kotlin.math.*

internal val LocalMapTileLoader = staticCompositionLocalOf<suspend (Context, Int, Int, Int) -> Bitmap?> {
    ::loadMapTile
}

@Composable
internal fun PlaceMap(
    latitude: Double, longitude: Double, zoom: Double, radius: Int,
    onMove: (Double, Double, Double) -> Unit, modifier: Modifier = Modifier
) {
    val camera = MapGeometry(latitude, longitude, zoom.coerceIn(MapGeometry.MIN_ZOOM, MapGeometry.MAX_ZOOM))
    var heightDp by remember { mutableDoubleStateOf(0.0) }
    val density = LocalDensity.current.density.toDouble()
    fun select(point: MapGeometry) = onMove(point.latitude, point.longitude, point.zoom)
    MapSurface(
        camera, onMove = ::select, modifier = modifier.onSizeChanged { heightDp = it.height / density },
        tag = "placeMap", minimumZoom = MapGeometry.MIN_ZOOM, pickOnTap = true,
        accessibility = Modifier.semantics {
            contentDescription = t("Wybrane miejsce", "Selected place")
            stateDescription = "%.5f°, %.5f°".format(latitude, longitude)
            customActions = camera.moveActions(heightDp, ::select)
        }
    ) {
        if (camera.zoom >= MapGeometry.PLACEMENT_ZOOM) {
            drawPin((radius * density / camera.metresPerDp).toFloat())
        }
    }
}

/** A single tile cache, gesture model and attribution for both embedded maps. */
@Composable
internal fun MapSurface(
    camera: MapGeometry,
    onMove: (MapGeometry) -> Unit,
    modifier: Modifier,
    tag: String,
    minimumZoom: Double,
    accessibility: Modifier,
    pickOnTap: Boolean = false,
    offlineDiagram: Boolean = false,
    overlay: DrawScope.() -> Unit
) {
    val context = LocalContext.current
    val loader = LocalMapTileLoader.current
    val density = LocalDensity.current.density.toDouble()
    val current by rememberUpdatedState(camera)
    val move by rememberUpdatedState(onMove)
    fun select(point: MapGeometry) = move(point)
    var viewport by remember { mutableStateOf(IntSize.Zero) }
    var dragging by remember { mutableStateOf(false) }
    var attempt by remember { mutableIntStateOf(0) }
    val images = remember(loader, offlineDiagram) { mutableStateMapOf<MapTile, ImageBitmap?>() }
    val tiles = if (offlineDiagram) emptyList() else camera.visibleTiles(viewport.width, viewport.height, density)
    val required = tiles.mapTo(mutableSetOf()) { it.tile }

    // Reproject tiles already on hand for one adjacent zoom level during a pinch.
    // Only the current level and viewport can ever request tiles from the provider.
    val level = camera.zoom.toInt()
    var lastLevel by remember { mutableIntStateOf(level) }
    var fallbackLevel by remember { mutableIntStateOf(level) }
    val previous = if (level != lastLevel) lastLevel else fallbackLevel
    val fallback = if (!offlineDiagram && abs(level - previous) == 1) {
        camera.visibleTiles(viewport.width, viewport.height, density, previous)
    } else emptyList()
    LaunchedEffect(level, required) {
        if (level != lastLevel) {
            fallbackLevel = lastLevel
            lastLevel = level
        }
        val keep = required + fallback.map { it.tile }
        images.keys.filter { it !in keep }.forEach { images.remove(it) }
    }
    required.forEach { tile ->
        key(tile) {
            LaunchedEffect(loader, attempt) {
                if (images[tile] != null) return@LaunchedEffect
                images.remove(tile)
                delay(160)
                snapshotFlow { dragging }.first { !it }
                val bitmap = loader(context, tile.zoom, tile.x, tile.y)
                ensureActive()
                images[tile] = bitmap?.asImageBitmap()
            }
        }
    }

    Box(modifier.clipToBounds().background(MaterialTheme.colorScheme.surfaceContainerHigh)) {
        Canvas(
            Modifier.matchParentSize().onSizeChanged { viewport = it }
                .testTag(tag).then(accessibility)
                .pointerInput(density, minimumZoom, pickOnTap, offlineDiagram) {
                    if (offlineDiagram) return@pointerInput
                    awaitEachGesture {
                        val down = awaitFirstDown()
                        var tap = true
                        var position = current
                        try {
                            do {
                                val event = awaitPointerEvent()
                                if (event.changes.any { it.isConsumed }) return@awaitEachGesture
                                val delta = event.calculatePan()
                                val scale = event.calculateZoom()
                                val first = event.changes.first()
                                if (event.changes.size > 1 || (first.position - down.position).getDistance() > viewConfiguration.touchSlop) {
                                    tap = false
                                    dragging = true
                                }
                                if (dragging && (delta != Offset.Zero || scale != 1f)) {
                                    val focus = event.calculateCentroid(useCurrent = false)
                                    position = position.transform(
                                        (focus.x - size.width / 2f) / density,
                                        (focus.y - size.height / 2f) / density,
                                        delta.x / density, delta.y / density, scale.toDouble(), minimumZoom
                                    )
                                    select(position)
                                    event.changes.forEach { it.consume() }
                                }
                                if (pickOnTap && tap && !first.pressed) {
                                    first.consume()
                                    select(position.tap(
                                        (first.position.x - size.width / 2f) / density,
                                        (first.position.y - size.height / 2f) / density
                                    ))
                                }
                            } while (event.changes.any { it.pressed })
                        } finally {
                            dragging = false
                        }
                    }
                }
        ) {
            for (layer in listOf(fallback, tiles)) for (rect in layer) {
                val image = images[rect.tile] ?: continue
                drawImage(image, dstOffset = IntOffset(rect.left, rect.top),
                    dstSize = IntSize(rect.right - rect.left, rect.bottom - rect.top))
            }
            overlay()
        }

        if (offlineDiagram) return@Box
        if (required.any { !images.containsKey(it) }) {
            LinearProgressIndicator(Modifier.fillMaxWidth().align(Alignment.TopCenter))
        }
        if (required.any { images.containsKey(it) && images[it] == null }) {
            FilledTonalButton(
                onClick = { attempt++ }, modifier = Modifier.align(Alignment.TopStart).padding(8.dp, 4.dp, 68.dp, 0.dp)
            ) {
                Icon(Icons.Default.BrokenImage, null)
                Spacer(Modifier.width(6.dp))
                Text(t("Spróbuj ponownie", "Try again"), maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
        Surface(
            Modifier.align(Alignment.BottomEnd).padding(8.dp),
            shape = RoundedCornerShape(24.dp), shadowElevation = 3.dp
        ) {
            Column {
                IconButton(
                    onClick = { select(camera.copy(zoom = min(MapGeometry.MAX_ZOOM, camera.zoom + 1))) },
                    enabled = camera.zoom < MapGeometry.MAX_ZOOM, modifier = Modifier.testTag(tag + "ZoomIn")
                ) { Icon(Icons.Default.Add, t("Przybliż mapę", "Zoom in on map")) }
                IconButton(
                    onClick = { select(camera.copy(zoom = max(minimumZoom, camera.zoom - 1))) },
                    enabled = camera.zoom > minimumZoom, modifier = Modifier.testTag(tag + "ZoomOut")
                ) { Icon(Icons.Default.Remove, t("Oddal mapę", "Zoom out on map")) }
            }
        }
        Text(
            "© OpenStreetMap contributors", fontSize = 11.sp, lineHeight = 14.sp,
            textDecoration = TextDecoration.Underline, color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.align(Alignment.BottomStart).padding(end = 64.dp)
                .background(MaterialTheme.colorScheme.surface.copy(alpha = .94f), RoundedCornerShape(topEnd = 8.dp))
                .clickable(role = Role.Button) { openUri(context, "https://www.openstreetmap.org/copyright") }
                .padding(horizontal = 8.dp, vertical = 5.dp)
        )
    }
}

private fun MapGeometry.moveActions(heightDp: Double, select: (MapGeometry) -> Unit): List<CustomAccessibilityAction> {
    val interval = max(5.0, metresPerDp * heightDp / 20)
    val increment = if (interval < 100) 5 else if (interval < 950) 10 else 100
    val metres = (interval / increment).roundToInt() * increment
    val step = metres / metresPerDp
    fun direction(label: String, x: Double, y: Double) = CustomAccessibilityAction(label.format("$metres m")) {
        select(transform(0.0, 0.0, -x, -y, 1.0))
        true
    }
    return listOf(
        direction(t("Na północ o %s", "Move %s north"), 0.0, -step),
        direction(t("Na południe o %s", "Move %s south"), 0.0, step),
        direction(t("Na wschód o %s", "Move %s east"), step, 0.0),
        direction(t("Na zachód o %s", "Move %s west"), -step, 0.0)
    )
}

private fun DrawScope.drawPin(radiusPx: Float) {
    val blue = Color(0xFF414FAE)
    drawCircle(blue.copy(alpha = .16f), radiusPx)
    drawCircle(Color.White, radiusPx, style = Stroke(4.dp.toPx()))
    drawCircle(blue, radiusPx, style = Stroke(2.dp.toPx()))
    drawMapPin(center, blue)
}

internal fun DrawScope.drawMapPin(tip: Offset, blue: Color) {
    translate(tip.x, tip.y) {
        val pin = Path().apply {
            moveTo(0f, 0f)
            cubicTo(-6.dp.toPx(), -7.dp.toPx(), -14.dp.toPx(), -16.dp.toPx(), -14.dp.toPx(), -24.dp.toPx())
            arcTo(androidx.compose.ui.geometry.Rect(-14.dp.toPx(), -38.dp.toPx(), 14.dp.toPx(), -10.dp.toPx()), 180f, 180f, false)
            cubicTo(14.dp.toPx(), -16.dp.toPx(), 6.dp.toPx(), -7.dp.toPx(), 0f, 0f)
            close()
        }
        drawPath(pin, Color.White, style = Stroke(4.dp.toPx(), join = StrokeJoin.Round))
        drawPath(pin, blue)
        drawCircle(Color.White, 5.dp.toPx(), Offset(0f, -24.dp.toPx()))
    }
}

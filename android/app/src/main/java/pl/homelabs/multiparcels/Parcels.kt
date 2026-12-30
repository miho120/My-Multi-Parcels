@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class,
    androidx.compose.foundation.layout.ExperimentalLayoutApi::class)

package pl.homelabs.multiparcels

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.graphics.toColorInt
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.delay
import org.json.JSONArray
import org.json.JSONObject

@Composable
fun ParcelsScreen(vm: ParcelViewModel, wide: Boolean) {
    val parcels = remember(vm.snapshot) { vm.snapshot.objects("parcels").associateBy { it.optString("id") } }
    val id = vm.selected
    val current = id?.let { parcels[it] }
    LaunchedEffect(id, current == null, vm.courierRequest) {
        if (vm.courierRequest?.id != id || current == null) vm.courierRequest = null
    }
    val state = rememberLazyListState()
    fun close() {
        vm.selected = null
        if (current?.optString("status") == "delivered") vm.reviewedDelivery()
    }
    BackHandler(enabled = id != null) { close() }
    LaunchedEffect(id, current?.optBoolean("unread")) {
        if (id != null && current?.optBoolean("unread") == true) vm.send("seen", "id" to id)
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val split = wide && maxWidth >= 684.dp
        val listWidth = (maxWidth * 0.41f).coerceIn(322.dp, 500.dp)
        Row(Modifier.fillMaxSize()) {
            if (split || id == null) {
                Box(if (split) Modifier.width(listWidth) else Modifier.fillMaxWidth()) {
                    ParcelList(vm, parcels, state)
                }
            }
            if (split) VerticalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            if (split || id != null) {
                Box(Modifier.weight(1f).fillMaxHeight(), contentAlignment = Alignment.Center) {
                    when {
                        current != null -> key(id) { ParcelDetails(vm, current, ::close) }
                        id == null -> EmptyPane(t("Wybierz paczkę", "Select a parcel"),
                            t("Szczegóły wybranej paczki pojawią się tutaj.", "Select a parcel to see its details here."))
                        else -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            EmptyPane(t("Paczka niedostępna", "Parcel unavailable"),
                                t("Ta paczka została usunięta z listy.", "This parcel was removed from the list."))
                            TextButton(onClick = ::close) { Text(t("Wróć do listy", "Back to list")) }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ParcelList(vm: ParcelViewModel, parcels: Map<String, JSONObject>, state: LazyListState) {
    val data = vm.snapshot
    val progress by vm.app.refreshProgress.collectAsStateWithLifecycle(initialValue = null)
    val prefs = data.optJSONObject("prefs") ?: JSONObject()
    val sections = data.objects("sections")
    val direction = prefs.optString("direction", "incoming")
    val scope = prefs.optString("scope", "active")
    val showHidden = prefs.optBoolean("showHidden")
    val filters = scope != "active" || prefs.strings("carriers").isNotEmpty() || prefs.strings("profileIDs").isNotEmpty() || showHidden
    val unread = parcels.values.any { it.optBoolean("unread") }
    val logins = data.objects("accounts").filter {
        it.optString("state") == "needsLogin" && it.optBoolean("isEnabled", true) && it.optBoolean("canUse", true)
    }.map { carrierName(it.optString("carrier")) }.distinct()
    var filterSheet by rememberSaveable { mutableStateOf(false) }
    var query by rememberSaveable { mutableStateOf(data.optString("search")) }
    var searching by rememberSaveable { mutableStateOf(query.isNotBlank()) }
    var refreshing by remember { mutableStateOf(false) }
    var contextID by remember { mutableStateOf<String?>(null) }

    fun refresh() {
        if (vm.busy || progress != null) return
        refreshing = true
        vm.send("refresh")
    }
    LaunchedEffect(vm.busy) { if (!vm.busy) refreshing = false }
    var requested by remember { mutableStateOf(data.optString("search")) }
    LaunchedEffect(query) {
        if (query != requested) {
            if (query.isNotBlank()) delay(200)
            requested = query
            vm.send("search", "text" to query)
        }
    }
    // Preserve the position when the user returns from a detail on a phone.
    var shownFilter by rememberSaveable { mutableStateOf(Triple(direction, scope, query)) }
    LaunchedEffect(direction, scope, query) {
        val next = Triple(direction, scope, query)
        if (shownFilter != next) {
            state.scrollToItem(0)
            shownFilter = next
        }
    }
    fun clearSearch() {
        searching = false
        query = ""
    }
    BackHandler(enabled = searching && vm.selected == null, onBack = ::clearSearch)
    val active = progress != null || (refreshing && vm.busy)
    val canRefresh = !vm.busy && !active
    Box(Modifier.fillMaxSize()) {
        val colors = MaterialTheme.colorScheme
        Column(Modifier.fillMaxSize()) {
            // Fade the surface over the first 16 dp without recomposing the header at the scroll boundary.
            Column(Modifier.fillMaxWidth().drawBehind {
                val fraction = if (state.firstVisibleItemIndex > 0) 1f
                    else (state.firstVisibleItemScrollOffset / 16.dp.toPx()).coerceIn(0f, 1f)
                drawRect(lerp(colors.surface, colors.surfaceContainerLow, fraction))
            }.testTag("parcelHeader")) {
                if (searching) {
                    val focus = remember { FocusRequester() }
                    val manager = LocalFocusManager.current
                    OutlinedTextField(
                        value = query, onValueChange = { query = it.take(160) },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth().padding(10.dp).focusRequester(focus).testTag("parcelQuery"),
                        placeholder = { Text(t("Szukaj paczki, nadawcy, numeru", "Search parcels, senders, numbers")) },
                        shape = CircleShape,
                        leadingIcon = {
                            IconButton(onClick = ::clearSearch) {
                                Icon(Icons.AutoMirrored.Filled.ArrowBack, t("Wróć", "Back"))
                            }
                        },
                        trailingIcon = {
                            if (query.isNotEmpty()) IconButton(onClick = { query = "" }) {
                                Icon(Icons.Filled.Close, t("Wyczyść", "Clear"))
                            }
                        },
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                        keyboardActions = KeyboardActions(onSearch = { manager.clearFocus() })
                    )
                    LaunchedEffect(Unit) { focus.requestFocus() }
                } else {
                    Row(Modifier.fillMaxWidth().heightIn(min = 64.dp).padding(start = 18.dp, end = 6.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Text(t("Paczki", "Parcels"), Modifier.weight(1f).semantics { heading() },
                            style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                        IconButton(onClick = { searching = true }, modifier = Modifier.testTag("searchParcels")) {
                            Icon(Icons.Default.Search, t("Szukaj paczki, nadawcy, numeru", "Search parcels, senders, numbers"))
                        }
                        IconButton(onClick = { filterSheet = true }, modifier = Modifier.testTag("filterParcels")) {
                            BadgedBox(badge = { if (filters) Badge() }) {
                                Icon(Icons.Default.Tune, t("Sortowanie i filtry", "Sorting and filters"))
                            }
                        }
                        IconButton(onClick = ::refresh, enabled = canRefresh, modifier = Modifier.testTag("loadParcels")
                            .semantics { contentDescription = t("Odśwież", "Refresh") }) {
                            if (active) {
                                CircularProgressIndicator(Modifier.size(22.dp).clearAndSetSemantics {}, strokeWidth = 2.dp)
                            } else {
                                Icon(Icons.Default.Refresh, null)
                            }
                        }
                    }
                }
                ParcelRefreshLine(progress, data.objects("accounts"), requested = active)
            }
            ParcelPullToRefresh(
                listState = state, enabled = canRefresh, onRefresh = ::refresh,
                hapticsEnabled = vm.settings.optBoolean("hapticsEnabled", true),
                modifier = Modifier.weight(1f)
            ) {
                LazyColumn(Modifier.fillMaxSize().testTag("parcelList"), state = state, contentPadding = PaddingValues(bottom = 105.dp)) {
                    // The filters scroll as part of the list. Only the toolbar and progress slot stay pinned.
                    item("filters") {
                        Column {
                            DirectionTabs(direction, counts = data.optJSONObject("directionCounts")) {
                                if (it != direction) vm.selected = null
                                vm.send("prefs", "direction" to it)
                            }
                            ScopeChips(direction, scope, data.optJSONObject("scopeCounts")) {
                                if (it != scope) vm.selected = null
                                vm.send("prefs", "scope" to it)
                            }
                        }
                    }
                    if (logins.isNotEmpty()) item("login") {
                        val names = logins.joinToString(", ")
                        val note = if (logins.size == 1) t("%s wymaga ponownego logowania", "%s needs you to log in again")
                            else t("%s wymagają ponownego logowania", "Please sign in again to %s")
                        Surface(onClick = { vm.openAccounts() }, shape = RoundedCornerShape(14.dp),
                            color = MaterialTheme.colorScheme.surfaceContainer, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) {
                            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(12.dp),
                                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                Icon(Icons.Default.Lock, null, Modifier.size(18.dp))
                                Text(note.format(names), Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
                                Icon(Icons.Default.ChevronRight, null, Modifier.size(18.dp))
                            }
                        }
                    }
                    if (sections.isEmpty()) item("empty") {
                        val start = parcels.isEmpty() && data.objects("accounts").isEmpty() && query.isEmpty()
                        Column(Modifier.fillMaxWidth().padding(18.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                            if (active) {
                                Text(t("Sprawdzam paczki…", "Checking parcels…"), Modifier.padding(vertical = 24.dp),
                                    color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
                            } else if (start) {
                                EmptyPane(t("Zacznij od numeru telefonu", "Start with a phone number"),
                                    t("Dodaj swoje numery i zaloguj się do przewoźników — paczki pojawią się tu same, bez wpisywania numerów przesyłek.",
                                        "Sign in to your carriers to see parcels automatically, without typing in tracking numbers."))
                                Button(onClick = { vm.openAccounts() }) { Text(t("Dodaj numer telefonu", "Add phone number")) }
                                TextButton(onClick = { vm.showAdd = true }) { Text(t("Dodaj paczkę po numerze", "Add by tracking number")) }
                            } else {
                                EmptyPane(t("Brak paczek", "No parcels"),
                                    t("Żadna paczka nie pasuje do wybranych filtrów.", "No parcels match these filters."))
                                if (query.isNotEmpty() || filters || scope != "all") {
                                    TextButton(onClick = {
                                        clearSearch()
                                        vm.send("prefs", "scope" to "all", "carriers" to JSONArray(), "profileIDs" to JSONArray())
                                    }) { Text(t("Pokaż wszystkie", "Show all")) }
                                }
                            }
                        }
                    }
                    sections.forEach { section ->
                        val groupID = section.optString("id")
                        val title = section.optString("title")
                        val ids = section.strings("rows")
                        val collapsed = section.optBoolean("collapsed")
                        if (title.isNotBlank()) item("group-$groupID") {
                            Row(Modifier.fillMaxWidth().clickable { vm.send("toggleSection", "id" to groupID) }
                                .heightIn(min = 48.dp).padding(horizontal = 18.dp).semantics { heading() },
                                verticalAlignment = Alignment.CenterVertically) {
                                Row(Modifier.weight(1f, fill = false), verticalAlignment = Alignment.CenterVertically) {
                                    Text(title, Modifier.weight(1f, fill = false), style = MaterialTheme.typography.titleSmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    Text(ids.size.toString(), Modifier.padding(start = 8.dp),
                                        style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                Icon(if (collapsed) Icons.Default.ExpandMore else Icons.Default.ExpandLess,
                                    if (collapsed) t("Pokaż", "Show") else t("Ukryj", "Hide"), Modifier.padding(start = 6.dp).size(20.dp))
                            }
                        }
                        if (!collapsed || title.isBlank()) items(ids, key = { "row-$groupID-$it" }, contentType = { "parcel" }) { key ->
                            parcels[key]?.let { parcel ->
                                ParcelRow(parcel, key == vm.selected, { vm.selected = key }, { contextID = key })
                            }
                        }
                    }
                    if (unread) item("seenAll") {
                        TextButton(onClick = { vm.send("seenAll") }, modifier = Modifier.padding(horizontal = 10.dp)) {
                            Icon(Icons.Default.DoneAll, null, Modifier.size(18.dp))
                            Spacer(Modifier.width(8.dp))
                            Text(t("Oznacz wszystkie jako przeczytane", "Mark all as read"))
                        }
                    }
                    if (data.optInt("hiddenCount") > 0) item("hidden") {
                        TextButton(onClick = { vm.send("prefs", "showHidden" to !showHidden) },
                            modifier = Modifier.padding(horizontal = 10.dp)) {
                            Icon(if (showHidden) Icons.Default.VisibilityOff else Icons.Default.Visibility, null, Modifier.size(18.dp))
                            Spacer(Modifier.width(8.dp))
                            Text((if (showHidden) t("Ukryte: %s — schowaj", "Hidden: %s — hide")
                            else t("Ukryte: %s — pokaż", "Hidden: %s — show")).format(data.optInt("hiddenCount")))
                        }
                    }
                }
            }
        }
        FloatingActionButton(onClick = { vm.showAdd = true }, containerColor = MaterialTheme.colorScheme.primary,
            contentColor = MaterialTheme.colorScheme.onPrimary, modifier = Modifier.align(Alignment.BottomEnd)
                .padding(18.dp).testTag("addParcel")) {
            Icon(Icons.Default.Add, t("Dodaj paczkę", "Add parcel"))
        }
    }
    if (filterSheet) SortSheet(vm, prefs) { filterSheet = false }
    contextID?.let { parcels[it] }?.let { parcel -> ParcelActions(vm, parcel) { contextID = null } }
    if (!filterSheet && contextID == null && !searching && !refreshing) AutomaticReleaseNotes(vm)
}

@Composable
private fun EmptyPane(title: String, subtitle: String) {
    Column(Modifier.widthIn(max = 410.dp).padding(vertical = 24.dp, horizontal = 16.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(Icons.Default.Inventory2, null, Modifier.size(44.dp), tint = MaterialTheme.colorScheme.primary)
        Text(title, style = MaterialTheme.typography.titleLarge, textAlign = TextAlign.Center)
        Text(subtitle, color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
internal fun DirectionTabs(
    current: String, counts: JSONObject? = null, select: (String) -> Unit
) {
    val directions = listOf("incoming", "outgoing")
    PrimaryTabRow(selectedTabIndex = if (current == "outgoing") 1 else 0, containerColor = Color.Transparent) {
        directions.forEach { key ->
            val incoming = key == "incoming"
            val label = when {
                counts != null && incoming -> t("Odbierane", "Receiving")
                counts != null -> t("Wysłane", "Sent")
                incoming -> t("Odbieram", "I’m receiving")
                else -> t("Wysyłam", "I’m sending")
            }
            Tab(selected = current == key, onClick = { select(key) }, modifier = Modifier.testTag("direction-$key")) {
                Row(Modifier.heightIn(min = 48.dp).padding(horizontal = 6.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(label, Modifier.weight(1f, fill = false), style = MaterialTheme.typography.titleSmall,
                        textAlign = TextAlign.Center)
                    if (counts != null) Text(counts.optInt(key).toString(), style = MaterialTheme.typography.labelLarge)
                }
            }
        }
    }
}

@Composable
private fun ScopeChips(direction: String, scope: String, counts: JSONObject? = null, select: (String) -> Unit) {
    val labels = mapOf(
        "active" to t("Aktywne", "Active"),
        "toPickup" to if (direction == "outgoing") t("Do nadania", "To send") else t("Do odbioru", "To collect"),
        "onTheWay" to t("W drodze", "In transit"), "finished" to t("Historia", "History"), "all" to t("Wszystkie", "All")
    )
    val index = labels.keys.indexOf(scope).coerceAtLeast(0)
    val scroll = rememberLazyListState(initialFirstVisibleItemIndex = index)
    var previousScope by rememberSaveable { mutableStateOf(scope) }
    // The filter sheet can change the selection while this row is off screen.
    LaunchedEffect(scope) {
        if (scope != previousScope && scroll.layoutInfo.visibleItemsInfo.none { it.index == index }) {
            scroll.scrollToItem(index)
        }
        previousScope = scope
    }
    LazyRow(state = scroll, contentPadding = PaddingValues(horizontal = 16.dp, vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        items(labels.keys.toList(), key = { it }) { key ->
            val n = counts?.optInt(key) ?: 0
            FilterChip(selected = key == scope, shape = CircleShape, modifier = Modifier.testTag("scope-$key"),
                onClick = { select(key) },
                label = { Text(labels.getValue(key) + if (n > 0 && key != "all") "  $n" else "") },
                colors = FilterChipDefaults.filterChipColors(
                    selectedContainerColor = MaterialTheme.colorScheme.onSurface,
                    selectedLabelColor = MaterialTheme.colorScheme.surface
                ))
        }
    }
}

internal fun groupedCode(code: String): String =
    if (code.length == 6 && code.all { it.isDigit() }) code.chunked(3).joinToString(" ") else code

internal fun spokenDigits(code: String) = code.filterNot { it.isWhitespace() }.toCharArray().joinToString(" ")

@Composable
internal fun ProfileDot(tag: JSONObject) {
    val color = runCatching { Color(tag.optString("colorHex").toColorInt()) }
        .getOrElse { MaterialTheme.colorScheme.primary }
    Box(Modifier.size(8.dp).background(color, CircleShape))
}

@Composable
internal fun ParcelTags(parcel: JSONObject) {
    parcel.objects("tags").forEach { tag ->
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            ProfileDot(tag)
            Text(tag.optString("name"), style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
internal fun CompartmentLabel(label: String, modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons.Default.Layers, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(18.dp))
        Text(label, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.primary)
    }
}

@Composable
internal fun ParcelRow(parcel: JSONObject, isCurrent: Boolean, view: () -> Unit, more: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val carrier = parcel.optString("carrier")
    val status = parcel.optString("status")
    val pending = parcel.optBoolean("isPickupPending")
    val next = if (pending) "" else parcel.optString("timeText")
    val info = parcel.optString("statusText")
    val eta = if (pending) "" else parcel.optString("etaLabel")
    val canShowCode = if (parcel.optString("direction") == "outgoing") status == "created" else status == "readyForPickup"
    val code = if (!pending && canShowCode) parcel.optString("code") else ""
    val subtitle = when {
        next.isBlank() || eta.isNotBlank() || info == next -> info
        status in setOf("outForDelivery", "inTransit", "exception") -> "$info · $next"
        else -> next
    }
    val unread = parcel.optBoolean("unread")
    val title = parcel.optString("title")
    val compartment = parcel.optString("compartmentLabel")
    val grouped = compartment.isNotBlank()
    val starts = grouped && parcel.optBoolean("startsCompartment")
    val ends = grouped && parcel.optBoolean("endsCompartment")
    val recipient = parcel.optString("recipient")
    val recipientLine = if (recipient.isNotBlank()) t("Odbiorca", "Recipient") + " · " + recipient else null
    val summary = buildList {
        if (unread) add(t("Nowa zmiana", "New update"))
        if (parcel.optBoolean("hidden")) add(t("Ukryta", "Hidden"))
        add(title)
        if (grouped) add(compartment)
        recipientLine?.let { add(it) }
        if (carrierName(carrier) != title) add(carrierName(carrier))
        addAll(parcel.objects("tags").map { it.optString("name") })
        add(subtitle)
        if (eta.isNotEmpty()) add(eta)
        if (code.isNotBlank()) add(parcel.optString("codeLabel") + " " + spokenDigits(code))
    }.joinToString(". ")
    // Each parcel remains its own click, long-press and TalkBack target.
    val top = if (grouped && !starts) 0.dp else 16.dp
    val bottom = if (grouped && !ends) 0.dp else 16.dp
    val background = when {
        isCurrent -> colors.primaryContainer
        grouped -> colors.primary.copy(alpha = .08f)
        else -> Color.Transparent
    }
    Column(Modifier.fillMaxWidth().padding(horizontal = 6.dp)
        .padding(top = if (starts) 4.dp else 0.dp, bottom = if (ends) 4.dp else 0.dp)
        .clip(RoundedCornerShape(top, top, bottom, bottom))
        .background(background)
        .combinedClickable(onClick = view, onLongClick = more, onLongClickLabel = t("Więcej", "More"),
            onClickLabel = t("Pokaż paczkę", "Show parcel"))
        .semantics { selected = isCurrent }
        .testTag("parcel-" + parcel.optString("id"))
        .padding(12.dp).clearAndSetSemantics { contentDescription = summary }) {
        if (starts) CompartmentLabel(compartment, Modifier.padding(bottom = 8.dp))
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(Modifier.padding(top = 2.dp)) {
                CarrierIcon(carrier, 40.dp)
                if (unread) Box(Modifier.align(Alignment.TopEnd).offset(4.dp, (-4).dp)
                    .size(14.dp).background(colors.surface, CircleShape)
                    .padding(2.dp).background(colors.primary, CircleShape))
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(title, style = MaterialTheme.typography.titleMedium,
                        fontWeight = if (unread) FontWeight.Bold else FontWeight.Medium)
                    if (parcel.optBoolean("hidden")) Icon(Icons.Default.VisibilityOff, null, Modifier.size(16.dp))
                    ParcelTags(parcel)
                }
                if (recipientLine != null) {
                    Text(recipientLine, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    StatusGlyph(parcel)
                    val label: @Composable (Modifier) -> Unit = { mod ->
                        Text(subtitle, mod, style = MaterialTheme.typography.bodyMedium,
                            color = if (parcel.optBoolean("urgent")) colors.error else colors.onSurfaceVariant)
                    }
                    if (code.isNotEmpty() && code.length <= 8 && LocalDensity.current.fontScale <= 1.24f) {
                        label(Modifier.weight(1f))
                        CodeLabel(code)
                    } else {
                        label(Modifier)
                    }
                }
                if (code.isNotBlank() && (code.length > 8 || LocalDensity.current.fontScale > 1.24f)) CodeLabel(code)
                if (eta.isNotBlank()) {
                    Row(Modifier.background(colors.surfaceContainer, RoundedCornerShape(7.dp))
                        .padding(horizontal = 7.dp, vertical = 3.dp),
                        horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Default.CalendarToday, null, Modifier.size(13.dp))
                        Text(eta, style = MaterialTheme.typography.labelMedium)
                    }
                }
                if (!pending) Countdown(parcel)
            }
        }
    }
}

@Composable
private fun CodeLabel(code: String) {
    Text(groupedCode(code), Modifier.background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(7.dp))
        .padding(horizontal = 8.dp, vertical = 3.dp), style = MaterialTheme.typography.labelLarge,
        fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold)
}

@Composable
internal fun StatusGlyph(parcel: JSONObject) {
    if (parcel.optBoolean("isPickupPending")) {
        Icon(Icons.Default.Schedule, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.primary)
        return
    }
    val status = parcel.optString("status")
    val sent = parcel.optString("direction") == "outgoing"
    val colors = MaterialTheme.colorScheme
    val dark = colors.surface.luminance() < 0.5
    val awaiting = (!sent && status == "readyForPickup") || (sent && status == "created")
    val color = when {
        awaiting -> Color(0xFFF0B732)
        status == "delivered" -> if (dark) Color(0xFF65D298) else Color(0xFF10743D)
        status == "exception" -> colors.error
        status in listOf("returned", "cancelled", "unknown", "created") -> colors.onSurfaceVariant
        else -> colors.primary
    }
    val mark = when {
        awaiting && !sent -> Icons.Default.ArrowDownward
        awaiting -> Icons.Default.ArrowUpward
        status == "delivered" -> Icons.Default.Check
        status == "exception" -> Icons.Default.PriorityHigh
        status == "cancelled" -> Icons.Default.Close
        status == "returned" -> Icons.Default.Replay
        else -> null
    }
    if (mark != null) {
        Icon(mark, contentDescription = null, modifier = Modifier.size(16.dp)
            .background(color, CircleShape).padding(2.dp), tint = if (color.luminance() > 0.4f) Color.Black else Color.White)
    } else {
        Canvas(Modifier.size(16.dp)) {
            val width = 1.7.dp.toPx()
            val inset = width / 2
            val radius = size.minDimension / 2 - inset
            val arc = when (status) { "inTransit" -> 120f; "outForDelivery" -> 240f; "readyForPickup" -> 300f; else -> 0f }
            if (arc > 0) {
                drawCircle(color, radius, style = Stroke(width))
                drawArc(color, -90f, arc, useCenter = true,
                    topLeft = Offset(inset * 3, inset * 3),
                    size = androidx.compose.ui.geometry.Size(size.width - 6 * inset, size.height - 6 * inset))
            } else {
                repeat(6) { drawArc(color, it * 60f, 35f, useCenter = false, topLeft = Offset(inset, inset),
                    size = androidx.compose.ui.geometry.Size(radius * 2, radius * 2),
                    style = Stroke(width, cap = StrokeCap.Round)) }
            }
        }
    }
}

@Composable
internal fun Countdown(parcel: JSONObject) {
    if (!parcel.has("fraction")) return
    val start = parcel.optLong("countdownStart")
    val estimated = parcel.has("estimatedCountdownEnd")
    val deadline = parcel.optLong(if (estimated) "estimatedCountdownEnd" else "deadline")
    val frozen = LocalStorePictures.current
    val current by produceState(System.currentTimeMillis(), start, deadline, frozen) {
        while (!frozen && start > 0 && value < deadline) {
            delay(minOf(60_000L, deadline - value))
            value = System.currentTimeMillis()
        }
    }
    // Between syncs the visual bar moves independently of networking and battery-intensive refreshes.
    val window = deadline - start
    val remaining = (deadline - current).coerceAtLeast(0)
    val day = 86_400_000f
    val live = !frozen && start > 0 && window > 0
    if (estimated && live && remaining == 0L) return
    val fraction = if (live) (remaining.toFloat() / window).coerceIn(0f, 1f)
        else parcel.optDouble("fraction", 0.0).coerceIn(0.0, 1.0).toFloat()
    val heat = when {
        !live -> parcel.optDouble("heat", 0.0).toFloat()
        remaining <= day -> 1f - .5f * remaining / day
        window > day -> .5f * (deadline - remaining - start) / (window - day)
        else -> 0f
    }.coerceIn(0f, 1f)
    val colors = MaterialTheme.colorScheme
    val amber = Color(0xFFF0B732)
    val color = if (heat < .5f) lerp(Color(0xFF209157), amber, heat * 2) else lerp(amber, colors.error, heat * 2 - 1)
    Box(Modifier.fillMaxWidth().padding(top = 4.dp).height(4.dp).testTag("pickupCountdown").clip(CircleShape)
        .background(if (fraction > 0) colors.surfaceContainerHighest else colors.error.copy(alpha = .3f))) {
        if (fraction > 0) Box(Modifier.fillMaxHeight().fillMaxWidth(fraction).background(color, CircleShape))
    }
}

@Composable
private fun SortSheet(vm: ParcelViewModel, prefs: JSONObject, onClose: () -> Unit) {
    val carriers = vm.snapshot.objects("parcels").map { it.optString("carrier") }.distinct().sortedBy { carrierName(it) }
    val profiles = vm.snapshot.objects("profiles")
    var direction by rememberSaveable { mutableStateOf(prefs.optString("direction", "incoming")) }
    var scope by rememberSaveable { mutableStateOf(prefs.optString("scope", "active")) }
    var sort by rememberSaveable { mutableStateOf(prefs.optString("sort", "eta")) }
    var grouping by rememberSaveable { mutableStateOf(prefs.optString("grouping", "status")) }
    var descending by rememberSaveable { mutableStateOf(prefs.optBoolean("sortDescending")) }
    var hidden by rememberSaveable { mutableStateOf(prefs.optBoolean("showHidden")) }
    var profileIDs by rememberSaveable { mutableStateOf(prefs.strings("profileIDs")) }
    var selectedCarriers by rememberSaveable { mutableStateOf(prefs.strings("carriers")) }
    fun List<String>.toggle(id: String) = if (id in this) this - id else this + id
    ModalBottomSheet(onDismissRequest = onClose, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.weight(1f, fill = false).fillMaxWidth().testTag("parcelFilterSheet")
            .padding(horizontal = 20.dp).verticalScroll(rememberScrollState())
            .padding(bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(t("Sortowanie i filtry", "Sorting and filters"), style = MaterialTheme.typography.headlineSmall)
            DirectionTabs(direction, counts = vm.snapshot.optJSONObject("directionCounts")) { direction = it }
            // Counts in the snapshot describe the saved filters, not pending edits.
            ScopeChips(direction, scope) { scope = it }
            ChipOptions(t("Sortuj według", "Sort by"), mapOf("eta" to t("Oczekiwana dostawa", "Expected delivery"),
                "shipped" to t("Data nadania", "Date sent"), "lastChange" to t("Ostatnia zmiana", "Last update"),
                "carrier" to t("Przewoźnik", "Carrier"), "name" to t("Nazwa", "Name")), listOf(sort)) { sort = it }
            FilterChip(selected = descending, onClick = { descending = !descending },
                label = { Text(t("Odwrócona kolejność", "Reverse order")) },
                leadingIcon = { Icon(if (descending) Icons.Default.ArrowDownward else Icons.Default.ArrowUpward, null, Modifier.size(18.dp)) })
            ChipOptions(t("Grupowanie", "Grouping"), mapOf("none" to t("Bez grupowania", "No grouping"),
                "profile" to t("Numer telefonu", "Phone number"), "carrier" to t("Przewoźnik", "Carrier"),
                "date" to t("Termin dostawy", "Delivery date"), "status" to t("Status", "Status")), listOf(grouping)) { grouping = it }
            if (profiles.isNotEmpty()) ChipOptions(t("Numer telefonu", "Phone number"),
                profiles.associate { it.optString("id") to it.optString("displayName") }, profileIDs) {
                profileIDs = profileIDs.toggle(it)
            }
            if (carriers.isNotEmpty()) ChipOptions(t("Przewoźnik", "Carrier"), carriers.associateWith { carrierName(it) },
                selectedCarriers) { selectedCarriers = selectedCarriers.toggle(it) }
            FilterChip(selected = hidden, onClick = { hidden = !hidden },
                label = { Text(t("Pokaż ukryte (%s)", "Show hidden (%s)").format(vm.snapshot.optInt("hiddenCount"))) },
                leadingIcon = { Icon(if (hidden) Icons.Default.Check else Icons.Default.VisibilityOff, null, Modifier.size(18.dp)) })
        }
        FlowRow(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
            TextButton(onClick = { vm.send("clearFilters"); onClose() }) { Text(t("Wyczyść filtry", "Clear filters")) }
            Button(modifier = Modifier.testTag("saveParcelFilters"), onClick = {
                if (direction != prefs.optString("direction") || scope != prefs.optString("scope")) vm.selected = null
                vm.send("prefs", "direction" to direction, "scope" to scope, "sort" to sort,
                    "sortDescending" to descending, "grouping" to grouping,
                    "profileIDs" to JSONArray(profileIDs), "carriers" to JSONArray(selectedCarriers), "showHidden" to hidden)
                onClose()
            }) { Text(t("Zapisz", "Save")) }
        }
    }
}

@Composable
internal fun ChipOptions(
    title: String, options: Map<String, String>, selected: List<String>, onClick: (String) -> Unit
) {
    Text(title, Modifier.semantics { heading() }, style = MaterialTheme.typography.titleSmall)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        options.forEach { (id, name) ->
            FilterChip(selected = id in selected, onClick = { onClick(id) }, label = { Text(name) },
                leadingIcon = if (id in selected) {
                    { Icon(Icons.Default.Check, null, Modifier.size(16.dp)) }
                } else null)
        }
    }
}

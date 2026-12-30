package pl.homelabs.multiparcels

import android.app.KeyguardManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.biometric.BiometricManager.Authenticators.*
import androidx.biometric.BiometricPrompt
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.*
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.google.android.play.core.review.ReviewManagerFactory
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.collectLatest

class MainActivity : FragmentActivity() {
    val vm by viewModels<ParcelViewModel> {
        viewModelFactory { initializer { ParcelViewModel(application as ParcelApplication) } }
    }
    var storePictures by mutableStateOf(false)
    private var prompting = false
    private var authorizeBackup: (() -> Unit)? = null
    private var cameFromBackground = true
    private lateinit var prompt: BiometricPrompt

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        prompt = BiometricPrompt(this, object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                prompting = false
                val backup = authorizeBackup
                authorizeBackup = null
                if (backup != null) {
                    if (!vm.locked && !vm.demo) backup()
                    return
                }
                vm.locked = false
                if (!vm.onboarding && !vm.demo) vm.send("refresh", "reason" to "appOpened")
            }
            override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                prompting = false
                authorizeBackup = null
            }
        })
        if (savedInstanceState == null) accept(intent)
        lifecycleScope.launch(Dispatchers.IO) { clearStaleShares(this@MainActivity) }
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                snapshotFlow { vm.settings.optInt("foregroundRefreshMinutes", 5) }.collectLatest { minutes ->
                    while (true) {
                        delay(minutes.coerceIn(1, 120) * 60_000L)
                        if (!vm.locked && !vm.onboarding && !vm.busy && !vm.demo) vm.send("refresh", "reason" to "foreground")
                    }
                }
            }
        }
        setContent {
            val theme = vm.settings.optString("theme")
            val dark = theme == "dark" || (theme != "light" && isSystemInDarkTheme())
            val view = LocalView.current
            SideEffect {
                with(WindowCompat.getInsetsController(window, view)) {
                    isAppearanceLightStatusBars = !dark
                    isAppearanceLightNavigationBars = !dark
                }
                applyPrivacy()
            }
            LaunchedEffect(vm.review) {
                if (vm.review) {
                    vm.review = false
                    val manager = ReviewManagerFactory.create(this@MainActivity)
                    manager.requestReviewFlow().addOnSuccessListener(this@MainActivity) {
                        manager.launchReviewFlow(this@MainActivity, it)
                    }
                }
            }
            CompositionLocalProvider(LocalStorePictures provides storePictures) {
                ParcelTheme(dark) {
                    Surface(Modifier.fillMaxSize()) {
                        key(vm.languageChoice) { AppContent(vm, ::unlock) }
                    }
                }
            }
        }
    }

    internal fun applyPrivacy() {
        if (vm.app.prefs.getBoolean("lock", false)) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) RecoveryClipboard.clearExpired(this)
    }

    override fun onResume() {
        super.onResume()
        applyPrivacy()
        if (android.os.SystemClock.elapsedRealtime() < vm.graceUntil) vm.locked = false
        vm.graceUntil = 0L
        if (vm.locked) unlock()
        else if (cameFromBackground && !vm.onboarding && !vm.demo) vm.send("refresh", "reason" to "appOpened")
        cameFromBackground = false
        vm.app.billing.refresh()
    }

    override fun onStop() {
        if (!isChangingConfigurations && !prompting) {
            cameFromBackground = true
            vm.graceUntil = if (vm.locked) 0L else android.os.SystemClock.elapsedRealtime() +
                vm.app.prefs.getInt("lockDelay", 0).coerceIn(0, 15) * 60_000L
            vm.locked = vm.app.prefs.getBoolean("lock", false)
        }
        super.onStop()
    }

    internal fun verifyBackup(action: () -> Unit) {
        if (prompting || vm.locked || vm.demo) return
        if (!getSystemService(KeyguardManager::class.java).isDeviceSecure) {
            vm.message(t("Ustaw blokadę ekranu urządzenia.", "Set a screen lock on your device."))
            return
        }
        authorizeBackup = action
        prompting = true
        val methods = if (Build.VERSION.SDK_INT >= 30) BIOMETRIC_STRONG or DEVICE_CREDENTIAL else BIOMETRIC_WEAK or DEVICE_CREDENTIAL
        prompt.authenticate(BiometricPrompt.PromptInfo.Builder()
            .setTitle(t("Szyfrowana kopia kont", "Encrypted account backup"))
            .setAllowedAuthenticators(methods).build())
    }

    private fun unlock() {
        if (prompting) return
        if (!getSystemService(KeyguardManager::class.java).isDeviceSecure) {
            vm.message(t("Ustaw blokadę ekranu urządzenia.", "Set a screen lock on your device."))
            return
        }
        prompting = true
        prompt.authenticate(BiometricPrompt.PromptInfo.Builder().setTitle(t("Odblokuj Multi Parcels", "Unlock Multi Parcels"))
            .setAllowedAuthenticators(BIOMETRIC_WEAK or DEVICE_CREDENTIAL).build())
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        accept(intent)
    }

    private fun accept(input: Intent) {
        vm.courierRequest = null
        // A notification, shortcut or share should go straight to its destination,
        // including the time spent asynchronously loading an incoming file.
        if (input.action != Intent.ACTION_MAIN || input.hasExtra("parcelID")) vm.releaseNotes.defer()
        when (input.action) {
            "$packageName.add" -> { vm.tab = 0; vm.showAdd = true }
            "$packageName.refresh" -> if (!vm.locked) vm.send("refresh", "reason" to "shortcut")
            Intent.ACTION_SEND, Intent.ACTION_VIEW -> {
                val clip = input.getStringExtra(Intent.EXTRA_TEXT) ?: input.dataString?.takeIf { input.scheme == "mymultiparcels" }
                if (clip != null && clip.length <= 32768) {
                    vm.payload = clip
                    return
                }
                val uri = input.data ?: androidx.core.content.IntentCompat.getParcelableExtra(input, Intent.EXTRA_STREAM, Uri::class.java)
                if (uri?.scheme != "content" || uri.authority == "$packageName.files") return
                lifecycleScope.launch {
                    vm.payload = withContext(Dispatchers.IO) {
                        runCatching { contentResolver.openInputStream(uri)?.use { stream ->
                            val bytes = ByteArray(8193)
                            var n = 0
                            while (n < bytes.size) {
                                val size = stream.read(bytes, n, bytes.size - n)
                                if (size <= 0) break
                                n += size
                            }
                            if (n in 1..8192) bytes.decodeToString(0, n) else null
                        } }.getOrNull()
                    }
                    if (vm.payload == null) vm.message(t("Nie można odczytać paczki.", "Could not read the parcel."))
                }
            }
            else -> input.getStringExtra("parcelID")?.let {
                vm.selected = it
                vm.tab = 0
                if (input.action == COURIER_ACTION) vm.courierRequest = CourierRequest(it)
            }
        }
    }
}

@Composable
private fun AppContent(vm: ParcelViewModel, unlock: () -> Unit) {
    ConfigDocuments(vm)
    BackupDialogs(vm)
    SyncPicker(vm)
    OrlenPhotoPicker(vm)
    val snackbar = remember { SnackbarHostState() }
    LaunchedEffect(Unit) { for (notice in vm.notices) snackbar.showSnackbar(notice) }
    val screen = vm.tab
    val hasData = vm.snapshot.has("settings")
    LaunchedEffect(screen, vm.locked, vm.onboarding, vm.snapshot.optJSONArray("parcels")?.length()) {
        if (screen == 0) vm.recordListVisit()
    }
    Box(Modifier.fillMaxSize()) {
        when {
            vm.locked -> Column(Modifier.align(Alignment.Center).safeDrawingPadding().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Icon(Icons.Default.Lock, null, Modifier.size(44.dp))
                if (!vm.app.getSystemService(KeyguardManager::class.java).isDeviceSecure) {
                    Text(t("Ustaw blokadę ekranu urządzenia.", "Set a screen lock on your device."))
                    TextButton(onClick = {
                        vm.app.startActivity(Intent(android.provider.Settings.ACTION_SECURITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }) { Text(t("Otwórz ustawienia systemu", "Open system settings")) }
                }
                Button(onClick = unlock, Modifier.padding(16.dp)) { Text(t("Odblokuj", "Unlock")) }
            }
            vm.startupError -> Button(onClick = { vm.send("snapshot") }, Modifier.align(Alignment.Center)) {
                Text(t("Spróbuj ponownie", "Try again"))
            }
            !hasData -> CircularProgressIndicator(Modifier.align(Alignment.Center))
            vm.showPro -> Paywall(vm.app.billing) { vm.showPro = false }
            else -> {
                CarrierTracking(vm)
                if (vm.onboarding) Onboarding(vm)
                else Navigation(vm)
                if (vm.showAdd && !vm.onboarding) AddParcelDialog(vm) { vm.showAdd = false }
                if (!vm.onboarding) vm.payload?.let { IncomingShare(vm, it) { vm.payload = null } }
            }
        }
        if (!vm.locked) SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).safeDrawingPadding().imePadding().padding(bottom = 78.dp))
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Navigation(vm: ParcelViewModel) {
    val tabs = listOf(t("Paczki", "Parcels"), t("Konta", "Accounts"), t("Ustawienia", "Settings"))
    val icons = listOf(Icons.Default.Inventory2, Icons.Default.AccountCircle, Icons.Default.Settings)
    val counts = listOf(if (vm.settings.optBoolean("badgeEnabled", true)) vm.snapshot.optInt("badge") else 0,
        if (vm.settings.optBoolean("numbersTabBadge", true)) vm.snapshot.optInt("accountsBadge") else 0, 0)
    val haptics = LocalHapticFeedback.current
    val select: (Int) -> Unit = { i ->
        if (i != vm.tab && vm.settings.optBoolean("hapticsEnabled", true))
            haptics.performHapticFeedback(HapticFeedbackType.SegmentTick)
        if (i == vm.tab && i == 0) vm.selected = null
        if (i != 2 || i == vm.tab) vm.settingsPage = null
        vm.tab = i
    }
    BackHandler(vm.tab != 0) { vm.tab = 0 }
    BoxWithConstraints(Modifier.fillMaxSize().safeDrawingPadding()) {
        val rail = maxWidth >= 600.dp
        val wide = maxWidth >= 840.dp
        val icon: @Composable (Int) -> Unit = { index ->
            BadgedBox(badge = { if (counts[index] > 0) Badge { Text(counts[index].toString()) } }) {
                Icon(icons[index], null)
            }
        }
        Row(Modifier.fillMaxSize()) {
            if (rail) NavigationRail(windowInsets = WindowInsets(0)) {
                Spacer(Modifier.height(36.dp))
                tabs.forEachIndexed { index, label ->
                    NavigationRailItem(selected = vm.tab == index, onClick = { select(index) }, icon = { icon(index) },
                        label = { Text(label) }, modifier = Modifier.testTag("tab-$index"))
                }
            }
            Column(Modifier.weight(1f)) {
                if (vm.demo && !LocalStorePictures.current) {
                    Surface(color = MaterialTheme.colorScheme.primaryContainer) {
                        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(t("Tryb demonstracyjny", "Demo mode"), Modifier.weight(1f), style = MaterialTheme.typography.labelLarge)
                            TextButton(onClick = { vm.send("exitDemo") {
                                vm.tab = 0; vm.selected = null
                                vm.onboarding = !vm.app.prefs.getBoolean("onboarded", false)
                            } }) { Text(t("Zakończ", "Exit")) }
                        }
                    }
                }
                Box(Modifier.weight(1f).fillMaxWidth()) {
                    when (vm.tab) {
                        1 -> AccountsScreen(vm)
                        2 -> SettingsScreen(vm, wide)
                        else -> ParcelsScreen(vm, wide)
                    }
                }
                // safeDrawingPadding already reserves the IME. Leave that space to the form.
                if (!rail && !WindowInsets.isImeVisible) NavigationBar(windowInsets = WindowInsets(0)) {
                    tabs.forEachIndexed { index, label ->
                        NavigationBarItem(selected = vm.tab == index, onClick = { select(index) },
                            icon = { icon(index) }, label = { Text(label) }, modifier = Modifier.testTag("tab-$index"))
                    }
                }
            }
        }
    }
}

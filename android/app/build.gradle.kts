import java.security.KeyFactory
import java.security.spec.X509EncodedKeySpec
import java.util.Base64

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

val keyPath = System.getenv("ANDROID_UPLOAD_KEYSTORE")
val androidAutoEnabled = when (System.getenv("ANDROID_AUTO")?.trim()?.lowercase()) {
    null, "", "true" -> true
    "false" -> false
    else -> error("ANDROID_AUTO must be true or false")
}
val sharedAssets = tasks.register<Sync>("sharedAssets") {
    from("../../shared/Localization") {
        include("*.json")
        into("assets/strings")
    }
    from("../../shared/Assets/Assets.xcassets/AppIcon.appiconset/icon-1024.png") {
        rename { "app_mark.png" }
        into("res/drawable-nodpi")
    }
    from("../../shared/Assets/Logos.xcassets") {
        include("icon-*.imageset/*@3x.png")
        eachFile { path = "res/drawable-nodpi/" + name.replace("icon-", "carrier_").replace("@3x","") }
        includeEmptyDirs = false
    }
    into(layout.buildDirectory.dir("generated/parcel"))
}

android {
    namespace = "pl.homelabs.multiparcels"
    compileSdk = 36
    defaultConfig {
        applicationId = namespace
        minSdk = 28
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
        targetSdk = 36
        versionCode = System.getenv("ANDROID_VERSION_CODE")?.toInt() ?: 1
        versionName = "1.1.1"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        val licenseKey = System.getenv("PLAY_LICENSE_KEY").orEmpty().filterNot { it.isWhitespace() }
        if (licenseKey.isNotEmpty()) {
            require(runCatching {
                KeyFactory.getInstance("RSA").generatePublic(X509EncodedKeySpec(Base64.getDecoder().decode(licenseKey)))
            }.isSuccess) { "PLAY_LICENSE_KEY must be the Base64 encoded RSA public key from Google Play Licensing." }
            logger.lifecycle("Google Play license key: valid RSA public key")
        } else {
            logger.lifecycle("Google Play license key: absent (first build or local testing)")
        }
        buildConfigField("String", "PLAY_LICENSE_KEY", "\"$licenseKey\"")
        buildConfigField("boolean", "ANDROID_AUTO", androidAutoEnabled.toString())
    }
    signingConfigs {
        if (!keyPath.isNullOrBlank()) {
            create("upload") {
                storeFile = file(keyPath)
                keyAlias = System.getenv("ANDROID_UPLOAD_KEY_ALIAS")
                keyPassword = System.getenv("ANDROID_UPLOAD_KEY_PASSWORD")
                storePassword = System.getenv("ANDROID_UPLOAD_STORE_PASSWORD")
            }
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("upload")
            isMinifyEnabled = false
        }
    }
    buildFeatures { compose = true; buildConfig = true }
    if (androidAutoEnabled) {
        sourceSets.getByName("debug").manifest.srcFile("src/auto/AndroidManifest.xml")
        sourceSets.getByName("release").manifest.srcFile("src/auto/AndroidManifest.xml")
    }
    sourceSets["main"].apply {
        assets.srcDir(layout.buildDirectory.dir("generated/parcel/assets"))
        res.srcDir(layout.buildDirectory.dir("generated/parcel/res"))
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    packaging {
        jniLibs.useLegacyPackaging = false
        resources.excludes.add("META-INF/{AL2.0,LGPL2.1}")
    }
    lint { abortOnError = true }
}
kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }
tasks.named("preBuild").configure { dependsOn(sharedAssets) }
tasks.matching { it.name.matches(Regex("merge(Debug|Release)NativeLibs")) }.configureEach {
    doFirst {
        val abis = if (name.contains("Release")) listOf("arm64-v8a", "x86_64") else listOf("x86_64")
        check(abis.all { file("src/main/jniLibs/$it/libparcel_jni.so").isFile }) {
            "Missing ParcelBridge. Run bash android/native/build.sh from the repository root."
        }
    }
}
dependencies {
    val bom = platform("androidx.compose:compose-bom:2025.10.01")
    implementation(bom)
    androidTestImplementation(bom)
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("androidx.fragment:fragment-ktx:1.8.9")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended:1.7.8")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.lifecycle:lifecycle-viewmodel-ktx:2.9.4")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.4")
    implementation("androidx.core:core-ktx:1.17.0")
    implementation("androidx.work:work-runtime-ktx:2.10.5")
    implementation("androidx.car.app:app:1.7.0")
    implementation("androidx.car.app:app-projected:1.7.0")
    implementation("androidx.webkit:webkit:1.14.0")
    implementation("androidx.biometric:biometric:1.1.0")
    implementation("androidx.credentials:credentials:1.5.0")
    implementation("androidx.credentials:credentials-play-services-auth:1.5.0")
    implementation("com.google.android.gms:play-services-location:21.3.0")
    implementation("com.google.android.play:review-ktx:2.0.2")
    implementation("com.android.billingclient:billing:8.3.0")
    implementation("com.google.zxing:core:3.5.3")
    implementation("com.journeyapps:zxing-android-embedded:4.3.0")
    testImplementation("junit:junit:4.13.2")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}

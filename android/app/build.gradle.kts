plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

// The release workflow stamps Desktop's manifest before all platform builds.
val appVersion = providers.gradleProperty("releaseVersion").orElse(provider {
    Regex("""(?m)^version = "([^"]+)"$""")
        .find(rootProject.file("../desktop/moon.mod").readText())
        ?.groupValues?.get(1) ?: error("Desktop version is missing")
}).get()
val versionParts = Regex("""(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]?)\.(0|[1-9][0-9]?)""")
    .matchEntire(appVersion)?.groupValues?.drop(1)?.map(String::toInt)
    ?: error("Android version must be major.minor.patch (major <= 9999, minor/patch <= 99)")
// +1 keeps 0.0.0 positive. This ordering agrees with the release version.
val appVersionCode = versionParts[0] * 10_000 + versionParts[1] * 100 + versionParts[2] + 1

android {
    namespace = "com.moonbit.openseek"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.moonbit.openseek.connect"
        minSdk = 26
        targetSdk = 36
        versionCode = appVersionCode
        versionName = appVersion
        // The Browser release built with this APK, which it also bundles.
        buildConfigField("String", "RELEASE_VERSION", "\"$appVersion\"")
    }
    signingConfigs {
        create("release") {
            providers.environmentVariable("OPENSEEK_ANDROID_KEYSTORE_PATH").orNull?.let {
                storeFile = file(it)
            }
            storePassword = providers.environmentVariable("OPENSEEK_ANDROID_KEYSTORE_PASSWORD").orNull
            keyAlias = providers.environmentVariable("OPENSEEK_ANDROID_KEY_ALIAS").orNull
            keyPassword = providers.environmentVariable("OPENSEEK_ANDROID_KEY_PASSWORD").orNull
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            buildConfigField("boolean", "FRONTEND_UPDATES", "true")
        }
        debug {
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-debug"
            // A debug build runs the frontend of its checkout unless
            // -PfrontendUpdates asks it to follow the published one.
            buildConfigField(
                "boolean", "FRONTEND_UPDATES", providers.gradleProperty("frontendUpdates").isPresent.toString()
            )
        }
    }
    buildFeatures {
        buildConfig = true
        compose = true
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    sourceSets["main"].assets.srcDir(layout.buildDirectory.dir("generated/consoleAssets"))
    sourceSets["test"].resources.srcDir("../../desktop/frontend/mobile_shell/fixtures")
}

val bundleConsole by tasks.registering(Sync::class) {
    val bundle = rootProject.layout.projectDirectory.dir("../desktop/dist/browser")
    from(rootProject.file("../desktop/styles/mobile_content.css"))
    // The document names the shared frontend under root-absolute /assets/
    // URLs, which the WebView answers from this bundle's assets directory.
    from(bundle) {
        // The release archive's precompressed copies are for openseek-api;
        // the WebView reads the APK's assets uncompressed.
        exclude("**/*.br", "**/*.gz")
    }
    into(layout.buildDirectory.dir("generated/consoleAssets"))
    doFirst {
        check(bundle.file("assets/frontend.js").asFile.isFile && bundle.file("index.html").asFile.isFile) {
            "Build the shared frontend first: node desktop/package/build.mjs browser --release"
        }
    }
}
tasks.named("preBuild") { dependsOn(bundleConsole) }

dependencies {
    implementation("androidx.activity:activity-ktx:1.9.3")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.webkit:webkit:1.15.0")
    implementation("androidx.browser:browser:1.10.0")
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("io.coil-kt:coil-compose:2.7.0")
    testImplementation("junit:junit:4.13.2")
    // Android's org.json is a stub in local unit tests.
    testImplementation("org.json:json:20240303")
}

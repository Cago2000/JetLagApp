import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

android {
    namespace = "com.example.jetlag_app"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.jetlag_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(flutter.minSdkVersion, 21)
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        val localFbFile = rootProject.file("../firebase.local.json")
        var localFbHost: String? = null
        var localFbAltHost: String? = null
        if (localFbFile.exists()) {
            val raw = localFbFile.readText()
            localFbHost = Regex("\"FIREBASE_INVITE_HOST\"\\s*:\\s*\"([^\"]+)\"")
                .find(raw)?.groupValues?.getOrNull(1)
            localFbAltHost = Regex("\"FIREBASE_INVITE_ALT_HOST\"\\s*:\\s*\"([^\"]+)\"")
                .find(raw)?.groupValues?.getOrNull(1)
        }
        manifestPlaceholders["firebaseInviteHost"] =
            (project.findProperty("FIREBASE_INVITE_HOST") as String?)?.trim()?.takeIf { it.isNotEmpty() }
                ?: System.getenv("FIREBASE_INVITE_HOST")?.trim()?.takeIf { it.isNotEmpty() }
                ?: localFbHost
                ?: "your-project.web.app"
        manifestPlaceholders["firebaseInviteAltHost"] =
            (project.findProperty("FIREBASE_INVITE_ALT_HOST") as String?)?.trim()?.takeIf { it.isNotEmpty() }
                ?: System.getenv("FIREBASE_INVITE_ALT_HOST")?.trim()?.takeIf { it.isNotEmpty() }
                ?: localFbAltHost
                ?: "your-project.firebaseapp.com"
    }

    val keystorePropertiesFile = rootProject.file("key.properties")
    val keystoreProperties = Properties()
    val hasReleaseKeystore = if (keystorePropertiesFile.exists()) {
        keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
        val storeFilePath = keystoreProperties.getProperty("storeFile")?.trim()
        !storeFilePath.isNullOrEmpty() && file(storeFilePath).exists()
    } else {
        false
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                // Signing with the debug keys when no android/key.properties is configured.
                signingConfigs.getByName("debug")
            }
        }
    }

    lint {
        // AGP 9.0's Android Lint calls Java 21's List.removeLast() on third-party
        // plugins when building release APKs under JDK 17.
        checkReleaseBuilds = false
        abortOnError = false
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

val releasesDir = rootProject.file("../releases")

val copyReleaseApkToReleases by tasks.registering {
    val apkReleaseDir = layout.buildDirectory.dir("outputs/apk/release")
    val flutterApkDir = layout.buildDirectory.dir("outputs/flutter-apk")
    doLast {
        releasesDir.mkdirs()
        val sourceDir = apkReleaseDir.get().asFile.takeIf { dir ->
            dir.exists() && dir.listFiles()?.any { it.extension == "apk" } == true
        } ?: flutterApkDir.get().asFile
        if (!sourceDir.exists()) return@doLast
        sourceDir.listFiles()
            ?.filter { it.isFile && it.name.endsWith("-release.apk") }
            ?.forEach { apk ->
                val targetName = if (apk.name == "app-release.apk") {
                    "jetlag-app-release.apk"
                } else {
                    apk.name.replaceFirst("app-", "jetlag-app-")
                }
                apk.copyTo(File(releasesDir, targetName), overwrite = true)
            }
    }
}

val copyReleaseBundleToReleases by tasks.registering {
    val bundleReleaseDir = layout.buildDirectory.dir("outputs/bundle/release")
    doLast {
        val aab = File(bundleReleaseDir.get().asFile, "app-release.aab")
        if (!aab.exists()) return@doLast
        releasesDir.mkdirs()
        aab.copyTo(File(releasesDir, "jetlag-app-release.aab"), overwrite = true)
    }
}

afterEvaluate {
    tasks.findByName("assembleRelease")?.finalizedBy(copyReleaseApkToReleases)
    tasks.findByName("bundleRelease")?.finalizedBy(copyReleaseBundleToReleases)
}

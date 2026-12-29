import java.util.Properties

// Upload key for the Play Store: android/key.properties (never in git)
val keystoreProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.iconformatter.icon_formatter"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        buildConfig = true
    }

    flavorDimensions += "distro"
    productFlavors {
        create("gplay") {
            dimension = "distro"
            buildConfigField("boolean", "IS_GITHUB_EDITION", "false")
            buildConfigField("boolean", "IS_GITHUB_BUILD", "false")
            buildConfigField("boolean", "IS_PRO_UNLOCKED_BY_DEFAULT", "false")
        }
        create("github") {
            dimension = "distro"
            buildConfigField("boolean", "IS_GITHUB_EDITION", "true")
            buildConfigField("boolean", "IS_GITHUB_BUILD", "true")
            buildConfigField("boolean", "IS_PRO_UNLOCKED_BY_DEFAULT", "true")
        }
    }

    defaultConfig {
        val isBetaBuild = project.hasProperty("testSuffix") || project.hasProperty("beta")
        applicationId = "com.n_studio"
        if (isBetaBuild) {
            applicationIdSuffix = ".test"
        }
        buildConfigField("boolean", "IS_BETA_BUILD", if (isBetaBuild) "true" else "false")
        manifestPlaceholders["appName"] = if (isBetaBuild) "N-Studio Beta" else "N-Studio"
        manifestPlaceholders["appIcon"] = if (isBetaBuild) "@mipmap/ic_launcher_beta" else "@mipmap/ic_launcher"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(24, flutter.minSdkVersion)
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (keystoreProps.containsKey("storeFile")) {
                storeFile = rootProject.file(keystoreProps.getProperty("storeFile"))
                storePassword = keystoreProps.getProperty("storePassword")
                keyAlias = keystoreProps.getProperty("keyAlias")
                keyPassword = keystoreProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            // without key.properties the debug key keeps `flutter run --release` working locally;
            // on CI (CI=true, set by GitHub Actions) a missing key is an error, never a debug-signed release
            signingConfig = when {
                keystoreProps.containsKey("storeFile") -> signingConfigs.getByName("release")
                System.getenv("CI") == "true" -> throw GradleException("Release signing key missing: write android/key.properties from the ANDROID_* secrets")
                else -> signingConfigs.getByName("debug")
            }
        }
    }

    sourceSets {
        getByName("main") {
            if (project.hasProperty("testSuffix") || project.hasProperty("beta")) {
                res.srcDir("src/beta/res")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("io.coil-kt:coil-compose:2.7.0")
    implementation("com.github.awxkee:aire:0.18.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    implementation("androidx.documentfile:documentfile:1.0.1")
    // Shizuku: shell-identity install and nothing_icon_pack selection (no root)
    implementation("dev.rikka.shizuku:api:13.1.5")
    implementation("dev.rikka.shizuku:provider:13.1.5")
    // on-device APK signing of the generated icon pack
    implementation("com.android.tools.build:apksig:8.7.3")
}

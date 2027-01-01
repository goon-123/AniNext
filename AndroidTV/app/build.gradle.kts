import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

// The key a build is signed with decides which build it can update. CI passes the
// project's own key when it has one; without it the APK gets this machine's debug key.
val keystore = providers.environmentVariable("ANINEXT_TV_KEYSTORE").orNull?.takeIf { it.isNotBlank() }

android {
    namespace = "com.aninext.tv"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.aninext.tv"
        minSdk = 24
        targetSdk = 35
        versionCode = 3
        versionName = "0.3.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    signingConfigs {
        if (keystore != null) create("project") {
            storeFile = file(keystore)
            storePassword = System.getenv("ANINEXT_TV_KEYSTORE_PASSWORD")
            keyAlias = System.getenv("ANINEXT_TV_KEY_ALIAS")
            keyPassword = System.getenv("ANINEXT_TV_KEYSTORE_PASSWORD")
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = false
            // No TV has an Intel processor, and VLC is large. Debug builds keep it for the emulator.
            ndk { abiFilters += setOf("armeabi-v7a", "arm64-v8a") }
            signingConfig = signingConfigs.getByName(if (keystore != null) "project" else "debug")
        }
    }
    buildFeatures { buildConfig = true }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    lint { abortOnError = true }
    packaging {
        resources.excludes += "META-INF/{AL2.0,LGPL2.1}"
        jniLibs {
            // VLC and libass both bring it. Either copy has everything the other one needs.
            pickFirsts += "**/libc++_shared.so"
            // Compressed: a much smaller download, onto TVs with slow Wi-Fi.
            useLegacyPackaging = true
        }
    }
}

kotlin { compilerOptions { jvmTarget.set(JvmTarget.JVM_17) } }

dependencies {
    // ass-media 0.5.1 is built against this Media3 version: move both together.
    val media3 = "1.8.0"
    implementation("androidx.media3:media3-exoplayer:$media3")
    implementation("androidx.media3:media3-exoplayer-hls:$media3")
    implementation("androidx.media3:media3-exoplayer-dash:$media3")
    implementation("androidx.media3:media3-datasource-okhttp:$media3")
    implementation("androidx.media3:media3-ui:$media3")
    implementation("io.github.peerless2012:ass-media:0.5.1")
    // The second player. Its package holds parts under the GPL: see README.md, "Licenses".
    implementation("org.videolan.android:libvlc-all:3.7.8")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("com.google.zxing:core:3.5.3")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20250517")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
}

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

android {
    namespace = "ch.getclav.quiz"
    compileSdk { version = release(37) { minorApiLevel = 2 } }
    ndkVersion = "30.0.16248370"

    defaultConfig {
        applicationId = "ch.getclav.quiz"
        minSdk = 28
        targetSdk = 37
        versionCode = 1
        versionName = "1.0"
        // Lokaler Dev-Server: ./gradlew installDebug -PquizServer=http://localhost:8787, dazu adb reverse tcp:8787 tcp:8787
        buildConfigField("String", "SERVER", "\"${providers.gradleProperty("quizServer").getOrElse("https://quiz.getclav.ch")}\"")
        // shortcut: nur 64-Bit-ARM; für x86-Emulatoren oder alte 32-Bit-Geräte build-core.sh um deren Ziel ergänzen.
        ndk { abiFilters += "arm64-v8a" }
    }

    // Schriften liegen einmal im Repo, bei der iPhone-App.
    sourceSets["main"].assets.directories.add("../../ios/ClavQuiz/Fonts")

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }
}

kotlin { compilerOptions { jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17 } }

// Baut den Rust-Kern vor jedem Build mit; ohne Änderungen in core/ ist cargo sofort fertig.
val buildCore = tasks.register<Exec>("buildCore") {
    val ndk = androidComponents.sdkComponents.ndkDirectory
    doFirst { environment("ANDROID_NDK", ndk.get().asFile.path) }
    commandLine("sh", rootProject.file("build-core.sh").path)
}
tasks.named("preBuild") { dependsOn(buildCore) }

dependencies {
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.material.icons.core)
    implementation(libs.androidx.activity.compose)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.okhttp)
    testImplementation(libs.junit)
}

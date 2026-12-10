group = "com.core.camera"
version = "1.0"

buildscript {
    repositories {
        google()
        mavenCentral()
    }

    dependencies {
        classpath("com.android.tools.build:gradle:8.13.1")
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.android.library")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

android {
    namespace = "com.core.camera"
    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        minSdk = 23
    }
}

dependencies {
    val cameraxVersion = "1.6.2"
    val faceDetectionMode =
        (rootProject.findProperty("coreCamera.faceDetection")?.toString()?.lowercase()) ?: "bundled"

    implementation("androidx.camera:camera-core:$cameraxVersion")
    implementation("androidx.camera:camera-camera2:$cameraxVersion")
    implementation("androidx.camera:camera-lifecycle:$cameraxVersion")
    implementation("com.google.guava:guava:33.5.0-android")

    when (faceDetectionMode) {
        "unbundled" -> implementation("com.google.android.gms:play-services-mlkit-face-detection:17.1.0")
        "none" -> compileOnly("com.google.mlkit:face-detection:16.1.7")
        else -> implementation("com.google.mlkit:face-detection:16.1.7")
    }
}

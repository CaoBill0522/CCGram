// The Android half of tdlib_native: TDLib itself (src/main/jniLibs, built by
// tool/build_tdlib_android.sh), loaded from Dart with DynamicLibrary.open, and a
// small Java plugin for the few channel methods Android can answer.
group = "dev.ccgram.tdlib_native"
version = "0.1.0"

plugins {
    id("com.android.library")
}

android {
    namespace = "dev.ccgram.tdlib_native"
    compileSdk = 36

    defaultConfig {
        minSdk = 24
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

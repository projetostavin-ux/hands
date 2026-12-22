plugins {
    id("com.android.application")
}

android {
    namespace = "lab.hands12.isolation"
    compileSdk = 35

    defaultConfig {
        applicationId = "lab.hands12.isolation"
        minSdk = 31
        targetSdk = 31
        versionCode = 1
        versionName = "1.0-lab"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test:core:1.6.1")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
}

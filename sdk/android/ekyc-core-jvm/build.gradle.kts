plugins {
    kotlin("jvm")
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

kotlin {
    jvmToolchain(17)
}

dependencies {
    implementation("net.java.dev.jna:jna:5.14.0")
    // Generated UniFFI Kotlin bindings from `crates/ekyc-core-ffi/bindings/kotlin`
    // can be compiled directly via `just test-android` or added as a generated source dir.
}

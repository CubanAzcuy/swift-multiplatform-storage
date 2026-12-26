plugins { id("com.android.library") }

// The Kotlin half: the app's folders, and the Keystore.
android {
    namespace = "dev.swiftmultiplatform.storage"
    compileSdk = 37
    defaultConfig { minSdk = 28; consumerProguardFiles("consumer-rules.pro") }
}

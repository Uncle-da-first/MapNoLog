import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Релизная подпись берётся из android/key.properties (в .gitignore).
// Debug-сертификат публично известен (alias `androiddebugkey`, пароль
// `android`), поэтому debug-подписанный APK может выпустить кто угодно
// с тем же именем пакета. Без key.properties сборка остаётся возможной
// локально, но такой артефакт нельзя публиковать.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKey = keystorePropertiesFile.exists()
if (hasReleaseKey) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "com.mapnolog.app"
    compileSdk = flutter.compileSdkVersion
    // NDK намеренно не задаётся: в проекте нет нативного C/C++ кода,
    // а установка NDK добавляет ~2.5 ГБ к размеру сборки.

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.mapnolog.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKey) {
                signingConfigs.getByName("release")
            } else {
                // Локальные прогоны без ключа остаются возможными, но
                // такой APK нельзя публиковать: он подписан debug-ключом.
                signingConfigs.getByName("debug")
            }
            // R8 не включаем: проверять релизную сборку на устройстве
            // пока негде, а необработанные keep-правила для плагина
            // mock-локации ломают приложение молча — уже в релизе.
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

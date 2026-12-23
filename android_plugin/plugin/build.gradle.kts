plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.liu.roomvideo"
    // 与 Godot 4.5.2 Android build template 一致
    compileSdk = 35

    defaultConfig {
        // Godot 4.5 默认 minSdk 24；原生文件选择器需 API 29+，
        // 低版本设备主逻辑应降级（见 README）。插件本身 24 可运行。
        minSdk = 24
    }

    buildTypes {
        release {
            // 插件不混淆：Godot 靠反射按类名/方法名找 @UsedByGodot 方法，
            // 混淆改名会导致单例方法找不到。主工程若开 R8 需自行加 keep 规则，
            // Godot 默认 gradle build 不开 minify。
            isMinifyEnabled = false
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }

    // 产物名：plugin/build/outputs/aar/RoomVideo-release.aar / RoomVideo-debug.aar
    base {
        archivesName.set("RoomVideo")
    }

    lint {
        abortOnError = false
    }
}

dependencies {
    // Godot Android library：官方做法是从 MavenCentral 拉
    // org.godotengine:godot:<版本>.stable（4.5.2 已确认在 Central 上架），
    // 不需要从 export templates 里挖 android_source / godot-lib.aar。
    // 用 compileOnly 而不是模板默认的 implementation：运行时 Godot 主工程
    // 的 gradle build 已自带 godot-lib AAR，插件再 implementation 会造成
    // 重复类/体积浪费；compileOnly 只在编译期提供 GodotPlugin 等 API。
    // Kotlin stdlib 由 Kotlin 插件自动引入，运行时由 Godot 主工程提供
    // （其 build template 本身就是 Kotlin 工程）。
    compileOnly("org.godotengine:godot:4.5.2.stable")
}

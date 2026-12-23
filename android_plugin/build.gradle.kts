// RoomVideo 插件根工程。版本与 Godot 4.5.2 的 Android build template 对齐
// （template 的 config.gradle: AGP 8.6.1 / compileSdk 35 / minSdk 24 / JDK 17），
// 避免插件 AAR 与主工程 Gradle 环境版本打架。
plugins {
    id("com.android.library") version "8.6.1" apply false
    id("org.jetbrains.kotlin.android") version "2.0.21" apply false
}

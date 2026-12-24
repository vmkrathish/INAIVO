allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
// file_picker 11 applies Kotlin itself only below Android Gradle Plugin 9; we build with `android.builtInKotlin=false` (Firebase
// plugins need it), so apply it here or its classes are never compiled. Remove when file_picker handles this.
subprojects {
    if (name == "file_picker") {
        pluginManager.withPlugin("com.android.library") { pluginManager.apply("org.jetbrains.kotlin.android") }
        tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
            compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)   // match the plugin's Java target
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}

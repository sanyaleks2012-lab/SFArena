allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

// Flutter ищет APK в <корень проекта>/build/app/outputs/flutter-apk/.
// Без этого перенаправления Gradle кладёт APK в android/app/build, и flutter build apk падает
// с "Gradle build failed to produce an .apk file".
val newBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    project.layout.buildDirectory.value(newBuildDir.dir(project.name))
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}

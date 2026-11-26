// Maven Central's main host rate-limits shared build machines, so prefer Google's mirror.
val centralMirror = "https://maven-central.storage-download.googleapis.com/maven2/"
fun RepositoryHandler.useCentralMirror() = configureEach {
    if (this is MavenArtifactRepository && url.toString().contains("repo.maven.apache.org")) {
        url = uri(centralMirror)
    }
}
allprojects {
    buildscript.repositories.useCentralMirror()
    repositories.useCentralMirror()
    buildscript.repositories.maven { url = uri(centralMirror) }
    repositories {
        maven { url = uri(centralMirror) }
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
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}

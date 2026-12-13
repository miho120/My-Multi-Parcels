pluginManagement {
    repositories {
        google()
        // Shared GitHub runner addresses may be rate limited by Maven Central.
        if (System.getenv("GITHUB_ACTIONS") == "true") maven("https://maven-central.storage-download.googleapis.com/maven2/")
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        // Shared GitHub runner addresses may be rate limited by Maven Central.
        if (System.getenv("GITHUB_ACTIONS") == "true") maven("https://maven-central.storage-download.googleapis.com/maven2/")
        mavenCentral()
    }
}
rootProject.name = "MultiParcels"
include(":app")

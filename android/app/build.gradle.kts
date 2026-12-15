import org.gradle.api.file.DirectoryProperty
import org.gradle.api.file.RegularFileProperty
import org.gradle.api.provider.Property
import org.gradle.api.tasks.Input
import org.gradle.api.tasks.InputFile
import org.gradle.api.tasks.Internal
import org.gradle.api.tasks.OutputDirectory
import org.gradle.api.tasks.PathSensitive
import org.gradle.api.tasks.PathSensitivity
import org.gradle.api.tasks.TaskAction
import org.gradle.process.ExecOperations
import javax.inject.Inject

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseKeystore = providers.environmentVariable("OLLAMA_ANDROID_RELEASE_KEYSTORE")
val releasePassword = providers.environmentVariable("OLLAMA_ANDROID_RELEASE_PASSWORD")
val projectRoot = rootProject.projectDir.parentFile
val prepareAgentPython = tasks.register<PrepareAgentPython>("prepareAgentPython") {
    val defaultPython = if (System.getProperty("os.name").startsWith("Windows")) "python" else "python3"
    executable.set(providers.environmentVariable("OLLAMA_PYTHON").orElse(defaultPython))
    script.set(projectRoot.resolve("scripts/prepare_agent_python.py"))
    localCache.set(projectRoot.resolve("build/agent-python-cache"))
    outputDirectory.set(layout.buildDirectory.dir("generated/agentPythonAssets"))
}

android {
    namespace = "io.github.vmscvx.ollama_chat"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.vmscvx.ollama_chat"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Flutter derives versionCode from pubspec.yaml or --build-number in CI.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            storeType = "PKCS12"
            storeFile = releaseKeystore.orNull?.let { file(it) }
            storePassword = releasePassword.orNull
            keyAlias = "ollama-chat"
            keyPassword = releasePassword.orNull
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
        }
    }
}

androidComponents.onVariants { variant ->
    variant.sources.assets?.addGeneratedSourceDirectory(prepareAgentPython, PrepareAgentPython::outputDirectory)
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

abstract class PrepareAgentPython @Inject constructor(
    private val processes: ExecOperations,
) : DefaultTask() {
    @get:Input abstract val executable: Property<String>
    @get:InputFile @get:PathSensitive(PathSensitivity.RELATIVE)
    abstract val script: RegularFileProperty
    @get:Internal abstract val localCache: DirectoryProperty
    @get:OutputDirectory abstract val outputDirectory: DirectoryProperty

    @TaskAction
    fun prepare() {
        val python = executable.get()
        val prepareScript = script.get().asFile
        val assets = outputDirectory.dir("agent_python/runtime").get().asFile
        val cache = localCache.get().asFile
        processes.exec {
            commandLine(
                python, prepareScript.absolutePath,
                "--out", assets.absolutePath,
                "--cache", cache.absolutePath,
            )
        }
    }
}

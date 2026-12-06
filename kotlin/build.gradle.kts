import com.vanniktech.maven.publish.JavadocJar
import com.vanniktech.maven.publish.KotlinJvm
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    kotlin("jvm") version "2.5.0"
    id("org.jetbrains.dokka-javadoc") version "2.3.0"
    id("com.vanniktech.maven.publish") version "0.37.0"
}

kotlin {
    // Java 8 bytecode, so the library runs on any JVM and on Android.
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_1_8)
        freeCompilerArgs.add("-Xjdk-release=1.8")
    }
    explicitApi()
}

java {
    sourceCompatibility = JavaVersion.VERSION_1_8
    targetCompatibility = JavaVersion.VERSION_1_8
}

dependencies {
    testImplementation(kotlin("test"))
    testRuntimeOnly("org.junit.platform:junit-platform-launcher")
}

tasks.test {
    useJUnitPlatform()
    // The shared vectors live at the repository root.
    systemProperty("base32key.vectors", rootDir.resolve("../test-vectors.json").absolutePath)
    systemProperty("base32key.version", providers.gradleProperty("VERSION_NAME").get())
    testLogging {
        events("failed")
        exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL
    }
}

tasks.jar {
    manifest {
        attributes("Automatic-Module-Name" to "io.github.ducminhquan.base32key")
    }
}

mavenPublishing {
    configure(KotlinJvm(javadocJar = JavadocJar.Dokka("dokkaGeneratePublicationJavadoc"), sourcesJar = true))
    publishToMavenCentral(automaticRelease = false)
    if (providers.gradleProperty("signingInMemoryKey").isPresent) {
        signAllPublications()
    }
    pom {
        name.set("base32-key")
        description.set(
            "Human-friendly Base32 keys with a check digit per group (222ET-3ZZGN): " +
                "product keys, vouchers, signed keys and key templates. Kotlin/JVM port of the base32-key npm package.",
        )
        inceptionYear.set("2026")
        url.set("https://github.com/ducminhquan/base32-key")
        licenses {
            license {
                name.set("MIT License")
                url.set("https://opensource.org/licenses/MIT")
                distribution.set("repo")
            }
        }
        developers {
            developer {
                id.set("ducminhquan")
                name.set("ducminhquan")
                url.set("https://github.com/ducminhquan")
            }
        }
        scm {
            url.set("https://github.com/ducminhquan/base32-key")
            connection.set("scm:git:https://github.com/ducminhquan/base32-key.git")
            developerConnection.set("scm:git:ssh://git@github.com/ducminhquan/base32-key.git")
        }
    }
}

tasks.withType<JavaCompile>().configureEach {
    options.compilerArgs.add("-Xlint:-options")
}

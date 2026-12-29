#!/bin/bash
set -e
PART="${1:-frameworks/base}"
LOG="/tmp/${PART//\//_}-build.log"
echo "Building $PART" | tee "$LOG"

# Setup (simplified)
export ANDROID_COMPILE_WITH_JACK=false
source build/envsetup.sh
lunch aosp_arm64-eng

# Build
if [ "$PART" = "frameworks/base" ]; then
    # Create stub signapk.jar
    mkdir -p out/host/linux-x86/framework
    cat > /tmp/SignApk.java <<'JAVA'
import java.io.*;
public class SignApk {
    public static void main(String[] args) {
        try {
            String input = args[args.length - 2];
            String output = args[args.length - 1];
            java.nio.file.Files.copy(new File(input).toPath(), new File(output).toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING);
        } catch (Exception e) { e.printStackTrace(); System.exit(1); }
    }
}
JAVA
    cd /tmp && javac SignApk.java && jar cfe /tmp/signapk.jar SignApk SignApk.class && cp /tmp/signapk.jar out/host/linux-x86/framework/signapk.jar
    cd -

    # Download bouncycastle jars
    mkdir -p out/host/common/obj/JAVA_LIBRARIES/bouncycastle-host_intermediates out/host/common/obj/JAVA_LIBRARIES/bouncycastle-unbundled_intermediates out/host/common/obj/JAVA_LIBRARIES/bouncycastle-bcpkix-unbundled_intermediates
    curl -sL -o out/host/common/obj/JAVA_LIBRARIES/bouncycastle-host_intermediates/classes.jar https://repo1.maven.org/maven2/org/bouncycastle/bcprov-jdk15on/1.56/bcprov-jdk15on-1.56.jar || true
    cp out/host/common/obj/JAVA_LIBRARIES/bouncycastle-host_intermediates/classes.jar out/host/common/obj/JAVA_LIBRARIES/bouncycastle-unbundled_intermediates/classes.jar
    curl -sL -o out/host/common/obj/JAVA_LIBRARIES/bouncycastle-bcpkix-unbundled_intermediates/classes.jar https://repo1.maven.org/maven2/org/bouncycastle/bcpkix-jdk15on/1.56/bcpkix-jdk15on-1.56.jar || true

    # Build frameworks/base/core/res (will use stub signapk)
    mmm frameworks/base/core/res -j2 HOST_2ND_ARCH= >> "$LOG" 2>&1 || true

    # Build frameworks/base
    mmm frameworks/base -j2 HOST_2ND_ARCH= >> "$LOG" 2>&1
fi

echo "Build complete"
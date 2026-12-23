#!/bin/bash
set -e

# Get current directory
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
cd "$SCRIPT_DIR"

# Function to fix install name in frameworks
fix_framework_install_name() {
    local framework_path="$1"
    echo "Fixing install name for: $framework_path"

    # Change the install name from @rpath/libSDL3.0.dylib to @rpath/SDL3.framework/SDL3
    install_name_tool -id "@rpath/SDL3.framework/SDL3" "$framework_path"

    # Verify the change
    otool -D "$framework_path"
}

# Check for iOS toolchain file
if [ ! -f "ios.toolchain.cmake" ]; then
    echo "iOS toolchain file not found. Downloading from github..."
    curl -L -o ios.toolchain.cmake https://raw.githubusercontent.com/leetal/ios-cmake/master/ios.toolchain.cmake
    if [ $? -ne 0 ]; then
        echo "Failed to download iOS toolchain file."
        exit 1
    fi
    echo "Downloaded iOS toolchain file."
fi

# Setup SDL3 if needed
if [ ! -d "SDL" ]; then
    source ./setup-sdl3-mac.sh
fi

# Camera and HIDAPI (Bluetooth) are optional: Apple requires every app that links
# this code to declare a camera and Bluetooth usage, even when it is never called.
# Without HIDAPI, game controllers still work through Apple's GameController framework.
SDL3_IOS_VARIANT=${SDL3_IOS_VARIANT:-"default"}
UNIVERSAL_DIR="build/ios/universal-$SDL3_IOS_VARIANT"
case "$SDL3_IOS_VARIANT" in
    default)
        UNIVERSAL_DIR="build/ios/universal"
        VARIANT_ARGS="-DSDL_CAMERA=OFF -DSDL_HIDAPI=OFF"
        ;;
    camera)
        VARIANT_ARGS="-DSDL_CAMERA=ON -DSDL_HIDAPI=OFF"
        ;;
    hidapi)
        VARIANT_ARGS="-DSDL_CAMERA=OFF -DSDL_HIDAPI=ON"
        ;;
    camera-hidapi)
        VARIANT_ARGS="-DSDL_CAMERA=ON -DSDL_HIDAPI=ON"
        ;;
    *)
        echo "Unknown SDL3_IOS_VARIANT: $SDL3_IOS_VARIANT (expected default, camera, hidapi or camera-hidapi)"
        exit 1
        ;;
esac
echo "iOS variant: $SDL3_IOS_VARIANT"

# Create output directories
mkdir -p build/ios/arm64
mkdir -p build/ios/simulator-arm64
mkdir -p build/ios/simulator-x86_64
mkdir -p build/ios/simulator-combined
mkdir -p "$UNIVERSAL_DIR"

# Build for iOS device (arm64)
echo "Building SDL3 for iOS (arm64)..."
cd "$SCRIPT_DIR"
mkdir -p SDL/build_ios_arm64
cd SDL/build_ios_arm64
cmake .. -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE=../../ios.toolchain.cmake \
    -DCMAKE_BUILD_TYPE=Release \
    -DPLATFORM=OS64 \
    -DCMAKE_C_FLAGS_RELEASE=-g \
    -DCMAKE_CXX_FLAGS_RELEASE=-g \
    -DCMAKE_OBJC_FLAGS_RELEASE=-g \
    -DCMAKE_OBJCXX_FLAGS_RELEASE=-g \
    -DENABLE_BITCODE=OFF \
    -DENABLE_ARC=ON \
    -DCMAKE_XCODE_ATTRIBUTE_ONLY_ACTIVE_ARCH=NO \
    -DDEPLOYMENT_TARGET=16.0 \
    -DSDL_SHARED=ON \
    -DSDL_STATIC=OFF \
    -DSDL_TESTS=OFF \
    $VARIANT_ARGS
ninja

# Create a framework for the device build
mkdir -p "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/Headers/SDL3"
mkdir -p "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/Modules"

# Look for the dynamic library in both the current directory and a potential lib/ subdirectory
if [ -f libSDL3.dylib ] || [ -f libSDL3.0.dylib ]; then
    # Copy the main library file
    if [ -f libSDL3.0.dylib ]; then
        cp libSDL3.0.dylib "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/SDL3"
        fix_framework_install_name "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/SDL3"
    else
        cp libSDL3.dylib "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/SDL3"
        fix_framework_install_name "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/SDL3"
    fi
elif [ -f lib/libSDL3.dylib ] || [ -f lib/libSDL3.0.dylib ]; then
    # Copy from lib/ directory
    if [ -f lib/libSDL3.0.dylib ]; then
        cp lib/libSDL3.0.dylib "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/SDL3"
        fix_framework_install_name "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/SDL3"
    else
        cp lib/libSDL3.dylib "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/SDL3"
        fix_framework_install_name "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/SDL3"
    fi
else
    echo "Error: SDL3 dynamic library not found in expected locations"
    find . -name "libSDL3*.dylib" -type f
    exit 1
fi

# Copy and organize headers within the framework
cp -R ../include/* "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/Headers/"

# Create a module map file for the framework
cat > "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/Modules/module.modulemap" << EOL
framework module SDL3 {
  umbrella header "SDL3/SDL.h"
  export *
  module * { export * }
}
EOL
cp -R ../include/* "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/Headers/"
cat > "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>English</string>
    <key>CFBundleExecutable</key>
    <string>SDL3</string>
    <key>CFBundleIdentifier</key>
    <string>org.libsdl.SDL3</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>SDL3</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1.0</string>
    <key>MinimumOSVersion</key>
    <string>16.0</string>
</dict>
</plist>
EOF

# Extract the debug symbols of the device build, needed to symbolicate crash
# reports and to upload apps without warnings, then strip them from the binary
echo "Generating dSYM..."
dsymutil "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/SDL3" -o "$SCRIPT_DIR/build/ios/arm64/SDL3.framework.dSYM"
strip -S "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/SDL3"

# Build for iOS Simulator (arm64)
echo "Building SDL3 for iOS Simulator (arm64)..."
cd "$SCRIPT_DIR"
mkdir -p SDL/build_ios_simulator_arm64
cd SDL/build_ios_simulator_arm64
cmake .. -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE=../../ios.toolchain.cmake \
    -DCMAKE_BUILD_TYPE=Release \
    -DPLATFORM=SIMULATORARM64 \
    -DENABLE_BITCODE=OFF \
    -DENABLE_ARC=ON \
    -DCMAKE_XCODE_ATTRIBUTE_ONLY_ACTIVE_ARCH=NO \
    -DDEPLOYMENT_TARGET=16.0 \
    -DSDL_SHARED=ON \
    -DSDL_STATIC=OFF \
    -DSDL_TESTS=OFF \
    $VARIANT_ARGS
ninja

# Create a framework for the simulator arm64 build
mkdir -p "$SCRIPT_DIR/build/ios/simulator-arm64/SDL3.framework/Headers"
mkdir -p "$SCRIPT_DIR/build/ios/simulator-arm64/SDL3.framework/Modules"

# Look for the dynamic library in both the current directory and a potential lib/ subdirectory
if [ -f libSDL3.dylib ] || [ -f libSDL3.0.dylib ]; then
    # Copy the main library file
    if [ -f libSDL3.0.dylib ]; then
        cp libSDL3.0.dylib "$SCRIPT_DIR/build/ios/simulator-arm64/SDL3.framework/SDL3"
        fix_framework_install_name "$SCRIPT_DIR/build/ios/simulator-arm64/SDL3.framework/SDL3"
    else
        cp libSDL3.dylib "$SCRIPT_DIR/build/ios/simulator-arm64/SDL3.framework/SDL3"
        fix_framework_install_name "$SCRIPT_DIR/build/ios/simulator-arm64/SDL3.framework/SDL3"
    fi
elif [ -f lib/libSDL3.dylib ] || [ -f lib/libSDL3.0.dylib ]; then
    # Copy from lib/ directory
    if [ -f lib/libSDL3.0.dylib ]; then
        cp lib/libSDL3.0.dylib "$SCRIPT_DIR/build/ios/simulator-arm64/SDL3.framework/SDL3"
        fix_framework_install_name "$SCRIPT_DIR/build/ios/simulator-arm64/SDL3.framework/SDL3"
    else
        cp lib/libSDL3.dylib "$SCRIPT_DIR/build/ios/simulator-arm64/SDL3.framework/SDL3"
        fix_framework_install_name "$SCRIPT_DIR/build/ios/simulator-arm64/SDL3.framework/SDL3"
    fi
else
    echo "Error: SDL3 dynamic library not found in expected locations"
    find . -name "libSDL3*.dylib" -type f
    exit 1
fi

# Copy and organize headers within the framework
cp -R ../include/* "$SCRIPT_DIR/build/ios/simulator-arm64/SDL3.framework/Headers/"

# Create a module map file for the framework
cp "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/Modules/module.modulemap" "$SCRIPT_DIR/build/ios/simulator-arm64/SDL3.framework/Modules/"
cp -R ../include/* "$SCRIPT_DIR/build/ios/simulator-arm64/SDL3.framework/Headers/"
cp "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/Info.plist" "$SCRIPT_DIR/build/ios/simulator-arm64/SDL3.framework/Info.plist"

# Build for iOS Simulator (x86_64)
echo "Building SDL3 for iOS Simulator (x86_64)..."
cd "$SCRIPT_DIR"
mkdir -p SDL/build_ios_simulator_x86_64
cd SDL/build_ios_simulator_x86_64
cmake .. -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE=../../ios.toolchain.cmake \
    -DCMAKE_BUILD_TYPE=Release \
    -DPLATFORM=SIMULATOR64 \
    -DENABLE_BITCODE=OFF \
    -DENABLE_ARC=ON \
    -DCMAKE_XCODE_ATTRIBUTE_ONLY_ACTIVE_ARCH=NO \
    -DDEPLOYMENT_TARGET=16.0 \
    -DSDL_SHARED=ON \
    -DSDL_STATIC=OFF \
    -DSDL_TESTS=OFF \
    $VARIANT_ARGS
ninja

# Create a framework for the simulator x86_64 build
mkdir -p "$SCRIPT_DIR/build/ios/simulator-x86_64/SDL3.framework/Headers"
mkdir -p "$SCRIPT_DIR/build/ios/simulator-x86_64/SDL3.framework/Modules"

# Look for the dynamic library in both the current directory and a potential lib/ subdirectory
if [ -f libSDL3.dylib ] || [ -f libSDL3.0.dylib ]; then
    # Copy the main library file
    if [ -f libSDL3.0.dylib ]; then
        cp libSDL3.0.dylib "$SCRIPT_DIR/build/ios/simulator-x86_64/SDL3.framework/SDL3"
        fix_framework_install_name "$SCRIPT_DIR/build/ios/simulator-x86_64/SDL3.framework/SDL3"
    else
        cp libSDL3.dylib "$SCRIPT_DIR/build/ios/simulator-x86_64/SDL3.framework/SDL3"
        fix_framework_install_name "$SCRIPT_DIR/build/ios/simulator-x86_64/SDL3.framework/SDL3"
    fi
elif [ -f lib/libSDL3.dylib ] || [ -f lib/libSDL3.0.dylib ]; then
    # Copy from lib/ directory
    if [ -f lib/libSDL3.0.dylib ]; then
        cp lib/libSDL3.0.dylib "$SCRIPT_DIR/build/ios/simulator-x86_64/SDL3.framework/SDL3"
        fix_framework_install_name "$SCRIPT_DIR/build/ios/simulator-x86_64/SDL3.framework/SDL3"
    else
        cp lib/libSDL3.dylib "$SCRIPT_DIR/build/ios/simulator-x86_64/SDL3.framework/SDL3"
        fix_framework_install_name "$SCRIPT_DIR/build/ios/simulator-x86_64/SDL3.framework/SDL3"
    fi
else
    echo "Error: SDL3 dynamic library not found in expected locations"
    find . -name "libSDL3*.dylib" -type f
    exit 1
fi

# Copy and organize headers within the framework
cp -R ../include/* "$SCRIPT_DIR/build/ios/simulator-x86_64/SDL3.framework/Headers/"

# Create a module map file for the framework
cp "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/Modules/module.modulemap" "$SCRIPT_DIR/build/ios/simulator-x86_64/SDL3.framework/Modules/"
cp -R ../include/* "$SCRIPT_DIR/build/ios/simulator-x86_64/SDL3.framework/Headers/"
cp "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/Info.plist" "$SCRIPT_DIR/build/ios/simulator-x86_64/SDL3.framework/Info.plist"

# Create a combined simulator framework
echo "Creating combined simulator framework..."
mkdir -p "$SCRIPT_DIR/build/ios/simulator-combined/SDL3.framework/Headers"
mkdir -p "$SCRIPT_DIR/build/ios/simulator-combined/SDL3.framework/Modules"

# Copy headers and modulemap
cp -R "$SCRIPT_DIR/build/ios/simulator-arm64/SDL3.framework/Headers/" "$SCRIPT_DIR/build/ios/simulator-combined/SDL3.framework/Headers/"
cp "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/Modules/module.modulemap" "$SCRIPT_DIR/build/ios/simulator-combined/SDL3.framework/Modules/"
cp "$SCRIPT_DIR/build/ios/arm64/SDL3.framework/Info.plist" "$SCRIPT_DIR/build/ios/simulator-combined/SDL3.framework/Info.plist"

# Create a universal binary for the simulator
lipo -create \
    "$SCRIPT_DIR/build/ios/simulator-arm64/SDL3.framework/SDL3" \
    "$SCRIPT_DIR/build/ios/simulator-x86_64/SDL3.framework/SDL3" \
    -output "$SCRIPT_DIR/build/ios/simulator-combined/SDL3.framework/SDL3"

# Fix the install name of the combined framework
fix_framework_install_name "$SCRIPT_DIR/build/ios/simulator-combined/SDL3.framework/SDL3"

# Create XCFramework
echo "Creating XCFramework..."
cd "$SCRIPT_DIR"
xcodebuild -create-xcframework \
    -framework "build/ios/arm64/SDL3.framework" \
    -debug-symbols "$SCRIPT_DIR/build/ios/arm64/SDL3.framework.dSYM" \
    -framework "build/ios/simulator-combined/SDL3.framework" \
    -output "$UNIVERSAL_DIR/SDL3.xcframework"

# Create a standard include directory structure alongside the XCFramework
echo "Creating standard include directory structure..."
mkdir -p "$UNIVERSAL_DIR/include"

# Copy headers to the standard include structure
cp -R SDL/include/* "$UNIVERSAL_DIR/include/"

# Create a README in the include directory explaining usage
cat > "$UNIVERSAL_DIR/include/README.md" << EOL
# SDL3 Headers for iOS

These headers are organized in a standard structure for cross-platform consistency.

## Usage in Cross-Platform Code

For cross-platform code that needs to compile on multiple platforms (Windows, macOS, iOS, Android),
include these headers as follows:

\`\`\`c
#include <SDL.h>
\`\`\`

## Integration with Xcode

1. Add this include directory to your Header Search Paths
2. Link against the SDL3 XCFramework

## Alternative Usage for iOS-only Code

For iOS-only code, you can also use the framework-style includes:

\`\`\`objc
#import <SDL3/SDL.h>
\`\`\`

Both approaches will work, but the first is recommended for cross-platform consistency.
EOL

# Create a build info file
echo "SDL3 for iOS (Universal)" > "$UNIVERSAL_DIR/build_info.txt"
echo "Variant: $SDL3_IOS_VARIANT" >> "$UNIVERSAL_DIR/build_info.txt"
echo "Configuration: Release" >> "$UNIVERSAL_DIR/build_info.txt"
echo "Architectures: arm64 (device), arm64/x86_64 (simulator)" >> "$UNIVERSAL_DIR/build_info.txt"
echo "Format: XCFramework" >> "$UNIVERSAL_DIR/build_info.txt"
echo "Deployment Target: 16.0+" >> "$UNIVERSAL_DIR/build_info.txt"

# Get the current SDL3 commit hash
cd SDL
CURRENT_SDL3_COMMIT=$(git rev-parse HEAD)
echo "SDL3 Commit: $CURRENT_SDL3_COMMIT" >> "../$UNIVERSAL_DIR/build_info.txt"
cd ..

echo "iOS build complete! Frameworks are available in:"
echo "  - build/ios/arm64/SDL3.framework (for iOS devices)"
echo "  - build/ios/simulator-arm64/SDL3.framework (for ARM64 simulators)"
echo "  - build/ios/simulator-x86_64/SDL3.framework (for x86_64 simulators)"
echo "  - build/ios/simulator-combined/SDL3.framework (combined simulators with both arm64 and x86_64)"
echo "  - $UNIVERSAL_DIR/SDL3.xcframework (XCFramework for all platforms)"
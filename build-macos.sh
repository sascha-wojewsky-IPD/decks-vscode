#!/bin/bash

binPath="./StreamDeckVSC/bin/Release/net8.0"
identifier="com.nicollasr.streamdeckvsc"
pluginName="$identifier.sdPlugin"
tempPluginPath="$binPath/$pluginName"

function clean() {
    rm -f "./$identifier.streamDeckPlugin"
    rm -rf "$tempPluginPath"
}

function build() {
    local target=$1
    dotnet clean ./StreamDeckVSC/StreamDeckVSC.csproj -c Release -r "$target"
    dotnet publish ./StreamDeckVSC/StreamDeckVSC.csproj -c Release -r "$target" --self-contained true -p:PublishSingleFile=false
}

function createUnifiedPlugin() {
    # Create plugin directory structure
    mkdir -p "$tempPluginPath"

    # Copy Windows build (all files from publish output)
    winPath="$binPath/win-x64/publish"
    if [ -d "$winPath" ]; then
        echo "Copying Windows build..."
        # Copy everything from Windows build
        cp -r "$winPath"/* "$tempPluginPath/"
    else
        echo "Windows build not found, skipping..."
    fi

    # Copy macOS files and overwrite platform-specific ones
    macPath="$binPath/osx-x64/publish"
    if [ -d "$macPath" ]; then
        echo "Copying macOS build..."
        # Copy all macOS files
        cp -r "$macPath"/* "$tempPluginPath/"

        # Make sure macOS executable is executable
        chmod +x "$tempPluginPath/$identifier"

        # Also make any .dylib files executable
        find "$tempPluginPath" -name "*.dylib" -exec chmod +x {} \;
    fi

    # Copy manifest and resources (these should be the same)
    cp "$macPath/manifest.json" "$tempPluginPath/"

    # Copy PropertyInspector and Images if they exist
    if [ -d "$macPath/PropertyInspector" ]; then
        cp -r "$macPath/PropertyInspector" "$tempPluginPath/"
    fi

    if [ -d "$macPath/Images" ]; then
        cp -r "$macPath/Images" "$tempPluginPath/"
    fi
}

function pack() {
    # Create .streamDeckPlugin archive (it's a zip file)
    cd "$binPath" || exit
    zip -r "../../../$identifier.streamDeckPlugin" "$pluginName"
    cd - > /dev/null
}

clean

# Build for both platforms
build "win-x64"
build "osx-x64"

createUnifiedPlugin
pack

# Cleanup
rm -rf "$tempPluginPath"

echo ""
echo "✅ Plugin created: $identifier.streamDeckPlugin"
echo ""
echo "To install:"
echo "  Double-click the .streamDeckPlugin file"
echo "  or copy to: ~/Library/Application Support/com.elgato.StreamDeck/Plugins/"

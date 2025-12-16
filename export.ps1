$binPath = ".\StreamDeckVSC/bin/Release/net8.0"
$identifier = "com.nicollasr.streamdeckvsc"
$pluginName = "$identifier.sdPlugin"
$tempPluginPath = "$binPath\$pluginName"

function clean() {
    Remove-Item ".\$identifier.streamDeckPlugin" -Force -ErrorAction SilentlyContinue
    Remove-Item $tempPluginPath -Force -Recurse -ErrorAction SilentlyContinue
}

function build($target) {
    dotnet clean -c Release -r $target
    dotnet build -c Release -r $target
}

function createUnifiedPlugin() {
    # Create plugin directory structure
    New-Item -ItemType Directory -Path $tempPluginPath -Force | Out-Null

    # Copy Windows executable
    $winPath = "$binPath\win-x64"
    Copy-Item "$winPath\com.nicollasr.streamdeckvsc.exe" -Destination $tempPluginPath -Force

    # Copy macOS executable
    $macPath = "$binPath\osx-x64"
    Copy-Item "$macPath\com.nicollasr.streamdeckvsc" -Destination $tempPluginPath -Force

    # Copy all other files from Windows build (manifest, PropertyInspector, Images, etc.)
    Get-ChildItem $winPath -Exclude "*.exe","*.dll","*.pdb","*.json","*.xml" -Recurse | ForEach-Object {
        $dest = $_.FullName.Replace($winPath, $tempPluginPath)
        $destDir = Split-Path $dest -Parent
        if (!(Test-Path $destDir)) {
            New-Item -ItemType Directory -Path $destDir -Force | Out-Null
        }
        Copy-Item $_.FullName -Destination $dest -Force
    }

    # Copy manifest, PropertyInspector, Images directories
    Copy-Item "$winPath\manifest.json" -Destination $tempPluginPath -Force
    Copy-Item "$winPath\PropertyInspector" -Destination $tempPluginPath -Recurse -Force -ErrorAction SilentlyContinue
    Copy-Item "$winPath\Images" -Destination $tempPluginPath -Recurse -Force -ErrorAction SilentlyContinue
}

function pack() {
    .\tools\DistributionTool.exe -b -i $tempPluginPath -o "$PSScriptRoot"
}

clean

foreach ($target in "win-x64", "osx-x64") {
    build $target
}

createUnifiedPlugin
pack

Remove-Item $tempPluginPath -Force -Recurse
#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cache=.build/smokeos-windows
name=smokeOS-Windows-x64
model=ggml-tiny.en-q5_1.bin
mkdir -p "$cache/licenses" dist
stage=$(mktemp -d "$cache/stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
out="$stage/$name"
fetch() {
    if [[ ! -s "$2" ]]; then
        curl -fsSL --retry 2 "$1" -o "$2.part"
        mv "$2.part" "$2"
    fi
}
fetch "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$model?download=true" "$cache/$model"
echo "c77c5766f1cef09b6b7d47f21b546cbddd4157886b3b5d6d4f709e91e66c7c2b  $cache/$model" | shasum -a 256 -c -
raw=https://raw.githubusercontent.com
fetch "$raw/openai/whisper/main/LICENSE" "$cache/licenses/Whisper.txt"
fetch "$raw/ggml-org/whisper.cpp/master/LICENSE" "$cache/licenses/whisper.cpp.txt"
fetch "$raw/sandrohanea/whisper.net/main/LICENSE" "$cache/licenses/Whisper.net.txt"
fetch "$raw/naudio/NAudio/master/license.txt" "$cache/licenses/NAudio.txt"
dotnet publish Windows/smokeOS.csproj -c Release -r win-x64 -o "$out"
cp "$cache/$model" Windows/README.md "$out/"
cp -R "$cache/licenses" "$out/"
mkdir -p "$out/runtimes/win-x64"
cp Windows/bin/Release/net10.0-windows10.0.19041.0/win-x64/runtimes/win-x64/*.dll "$out/runtimes/win-x64/"
packages=${NUGET_PACKAGES:-"$HOME/.nuget/packages"}
for package in microsoft.netcore.app.runtime.win-x64 microsoft.windowsdesktop.app.runtime.win-x64; do
    version=$(python3 -c 'import json,sys; print(next(x["version"][1:].split(",")[0] for f in json.load(open("Windows/obj/project.assets.json"))["project"]["frameworks"].values() for x in f["downloadDependencies"] if x["name"].lower()==sys.argv[1]))' "$package")
    for notice in "$packages/$package/$version"/{LICENSE*,THIRD-PARTY*}; do
        if [[ -f "$notice" ]]; then cp "$notice" "$out/licenses/$package-${notice##*/}"; fi
    done
done
(cd "$stage" && zip -q -1 -r "$name.zip" "$name")
unzip -tq "$stage/$name.zip"
mv "$stage/$name.zip" "dist/$name.zip"
shasum -a 256 "dist/$name.zip"

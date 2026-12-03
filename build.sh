#!/bin/sh
# Build the installable .plasmoid archive from ./package
set -e
cd "$(dirname "$0")"
version=$(python3 -c 'import json;print(json.load(open("package/metadata.json"))["KPlugin"]["Version"])')
out="hs110plugs-$version.plasmoid"
rm -f "$out"
(cd package && zip -qr "../$out" metadata.json contents -x '*__pycache__*')
echo "$out"

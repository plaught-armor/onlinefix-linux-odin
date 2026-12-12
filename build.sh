#!/bin/sh
# Builds ofl into build/. Pass -debug (or other odin flags) after.
set -e
cd "$(dirname "$0")"
mkdir -p build
version=$(git describe --tags --always --dirty 2>/dev/null || echo 0.1.0)
odin build src -out:build/ofl -define:OFL_VERSION="$version" -vet -strict-style -warnings-as-errors "$@"

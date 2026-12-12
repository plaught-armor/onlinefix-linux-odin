#!/bin/sh
# Builds ofl into build/. Pass -debug (or other odin flags) after.
set -e
cd "$(dirname "$0")"
mkdir -p build
odin build src -out:build/ofl -vet -strict-style -warnings-as-errors "$@"

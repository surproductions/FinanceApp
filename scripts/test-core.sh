#!/bin/sh
# Runs the money-logic tests on Linux through Docker. On a Mac, `swift test` is enough.
cd "$(dirname "$0")/.." && docker run --rm -v "$PWD:/src" -v glide-build:/src/.build -w /src swift:6.2 swift test --parallel "$@"

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/sources.sh
mkdir -p build
python3 Scripts/dependencies.py bundle build/Glyph.js
libs=(-lcrypto -lm)
if [[ "$(uname)" == Darwin ]]; then libs=(-lcompression); fi
for test in Tests/codec_test.c "$core/tests/transfermate.c" "$core/tests/large.c" Tests/optical.c Tests/volumes.c; do
  cc -Wall -Wextra -O2 -fsanitize=address,undefined "$test" "${codec[@]}" "${libs[@]}" -o build/tests
  build/tests
done
node Tests/glyph.cjs
cc -Wall -Wextra -O2 -fsanitize=address,undefined -ICodec Tests/optics.c Codec/Optics.c -lm -o build/optics
node Tests/optics.cjs

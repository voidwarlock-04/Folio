#!/bin/sh
set -eu
cd "$(dirname "$0")"
app=build/Folio.app
res="$app/Contents/Resources"
mkdir -p "$res" "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
cp edit.py conversion.py drawing.py pdfops.py lettering.py Folio.icns LICENSE "$res/"
/usr/bin/python3 -m pip install --disable-pip-version-check --no-compile --only-binary=:all: --target "$res" --upgrade -r requirements.txt
swiftc -module-cache-path build/modules main.swift Diagnostics.swift Recovery.swift SupportTests.swift Glass.swift Inspector.swift Pages.swift Vectors.swift Convert.swift Markup.swift GlassTests.swift -o "$app/Contents/MacOS/Folio"
codesign --force --sign - "$app"
codesign --verify "$app"
if [ "${1:-}" = "--test" ]; then
    "$app/Contents/MacOS/Folio" --test
    "$app/Contents/MacOS/Folio" --window-test
    "$app/Contents/MacOS/Folio" --support-test
    PYTHONPATH="$res" /usr/bin/python3 -B test_editor.py
    PYTHONPATH="$res" /usr/bin/python3 -B test_conversion.py
fi

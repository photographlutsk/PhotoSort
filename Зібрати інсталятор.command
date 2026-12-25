#!/bin/bash
# Подвійний клік у Finder — збирає PhotoSort.dmg і PhotoSort.pkg
cd "$(dirname "$0")"
xattr -cr . 2>/dev/null
chmod +x build.sh
./build.sh
echo ""
read -n 1 -s -r -p "Натисніть будь-яку клавішу, щоб закрити…"

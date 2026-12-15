#!/bin/bash

PLUGIN_ID="org.kde.plasma.claudeusage"
INSTALL_DIR="$HOME/.local/share/plasma/plasmoids/$PLUGIN_ID"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "Installing Claude Usage widget..."

mkdir -p "$INSTALL_DIR"
# Start from a clean contents/ so files removed from the widget (e.g. old
# scripts) do not stay behind in the installed copy
rm -rf "$INSTALL_DIR/contents"
cp -r "$SCRIPT_DIR/contents" "$INSTALL_DIR/"
cp "$SCRIPT_DIR/metadata.json" "$INSTALL_DIR/"

echo "Installed to $INSTALL_DIR"
echo ""
echo "Restart Plasma to apply changes:"
echo "  kquitapp6 plasmashell && kstart plasmashell"

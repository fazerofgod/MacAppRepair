#!/usr/bin/env bash
# install_quick_action.sh - Installation de l'Action Rapide avec détection dynamique de Python

set -euo pipefail

SERVICES_DIR="$HOME/Library/Services"
WORKFLOW_NAME="Réparer l'application.workflow"
WORKFLOW_PATH="$SERVICES_DIR/$WORKFLOW_NAME"

echo "=== Installation de l'action rapide Finder 'Réparer l'application' ==="

mkdir -p "$SERVICES_DIR"
rm -rf "$WORKFLOW_PATH"
mkdir -p "$WORKFLOW_PATH/Contents"

cat << 'EOF' > "$WORKFLOW_PATH/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>NSServices</key>
	<array>
		<dict>
			<key>NSBackgroundColorName</key>
			<string>background</string>
			<key>NSIconName</key>
			<string>NSApplicationIcon</string>
			<key>NSMenuItem</key>
			<dict>
				<key>default</key>
				<string>Réparer l'application</string>
			</dict>
			<key>NSMessage</key>
			<string>runWorkflowAsService</string>
			<key>NSRequiredContext</key>
			<dict>
				<key>NSServiceCategory</key>
				<string>public.item</string>
			</dict>
			<key>NSSendFileTypes</key>
			<array>
				<string>public.item</string>
				<string>com.apple.application-bundle</string>
			</array>
		</dict>
	</array>
</dict>
</plist>
EOF

cat << EOF > "$WORKFLOW_PATH/Contents/document.wflow"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>AMApplicationBuild</key>
	<string>523</string>
	<key>AMApplicationVersion</key>
	<string>2.10</string>
	<key>AMDocumentVersion</key>
	<string>2</string>
	<key>actions</key>
	<array>
		<dict>
			<key>action</key>
			<dict>
				<key>AMAccepts</key>
				<dict>
					<key>Container</key>
					<string>List</string>
					<key>Optional</key>
					<true/>
					<key>Types</key>
					<array>
						<string>com.apple.cocoa.path</string>
					</array>
				</dict>
				<key>AMActionVersion</key>
				<string>2.0.3</string>
				<key>AMApplication</key>
				<array>
					<string>Automator</string>
				</array>
				<key>ActionBundlePath</key>
				<string>/System/Library/Automator/Run Shell Script.action</string>
				<key>ActionName</key>
				<string>Exécuter un script Shell</string>
				<key>ActionParameters</key>
				<dict>
					<key>COMMAND_STRING</key>
					<string>PROJECT_DIR="\$HOME/Documents/Perso/scripts/macos_app_repair"
cd "\$PROJECT_DIR" || exit 1

if [ -x "\$PROJECT_DIR/.venv/bin/python" ]; then
    PYTHON_BIN="\$PROJECT_DIR/.venv/bin/python"
elif command -v python3 &gt;/dev/null 2&gt;&amp;1; then
    PYTHON_BIN="\$(command -v python3)"
else
    PYTHON_BIN="/usr/bin/python3"
fi

OUTPUT=\$(\"\$PYTHON_BIN\" macos_app_repair.py "\$@" 2&gt;&amp;1)
EXIT_CODE=\$?

if [ \$EXIT_CODE -ne 0 ]; then
    ESCAPED_OUT=\$(echo "\$OUTPUT" | sed 's/\\\\/\\\\\\\\/g' | sed 's/"/\\\\"/g')
    osascript -e "tell application \"Finder\" to display dialog \"Erreur d'exécution :\\n\\n\$ESCAPED_OUT\" buttons {\"OK\"} default button \"OK\" with icon stop with title \"macos_app_repair ❌\""
fi
</string>
					<key>CheckedForUserDefaultShell</key>
					<true/>
					<key>inputMethod</key>
					<integer>1</integer>
					<key>shell</key>
					<string>/bin/zsh</string>
					<key>source</key>
					<string></string>
				</dict>
				<key>BundleIdentifier</key>
				<string>com.apple.RunShellScript</string>
				<key>CFBundleVersion</key>
				<string>2.0.3</string>
			</dict>
		</dict>
	</array>
	<key>workflowMetaData</key>
	<dict>
		<key>applicationBundleID</key>
		<string>com.apple.finder</string>
		<key>inputTypeIdentifier</key>
		<string>com.apple.Automator.fileSystemObject</string>
		<key>outputTypeIdentifier</key>
		<string>com.apple.Automator.nothing</string>
		<key>serviceInputTypeIdentifier</key>
		<string>com.apple.Automator.fileSystemObject</string>
		<key>serviceOutputTypeIdentifier</key>
		<string>com.apple.Automator.nothing</string>
		<key>workflowTypeIdentifier</key>
		<string>com.apple.Automator.servicesMenu</string>
	</dict>
</dict>
</plist>
EOF

chmod -R 755 "$WORKFLOW_PATH"
/System/Library/CoreServices/pbs -flush 2>/dev/null || true

echo "✅ Action Rapide réinstallée avec succès !"
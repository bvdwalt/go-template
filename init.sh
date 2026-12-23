#!/usr/bin/env bash
# Usage: ./init.sh <app-name> <github-owner> <module-path> <description>
# Example: ./init.sh mytool bvdwalt github.com/bvdwalt/mytool "A tool that does things"
set -euo pipefail

APP_NAME="${1:?Usage: ./init.sh <app-name> <github-owner> <module-path> <description>}"
GITHUB_OWNER="${2:?Missing github-owner}"
MODULE_PATH="${3:?Missing module-path}"
APP_DESCRIPTION="${4:?Missing description}"
YEAR=$(date +%Y)

echo "Initializing project: $APP_NAME"

# Replace placeholders in files
find . -not -path './.git/*' -not -path './web/node_modules/*' -not -path './web/dist/*' -type f \( \
    -name "*.yaml" -o -name "*.yml" -o \
    -name "go.mod" -o -name "justfile" -o -name "LICENSE" -o \
    -name "*.go" -o -name "*.md" -o \
    -name ".gitignore" -o \
    -name "Dockerfile*" -o \
    -name "*.ts" -o -name "*.svelte" -o -name "*.js" -o \
    -name "*.json" -o -name "*.html" -o -name "*.css" \
\) | while read -r file; do
    sed -i.bak \
        -e "s|APP_NAME|$APP_NAME|g" \
        -e "s|GITHUB_OWNER|$GITHUB_OWNER|g" \
        -e "s|MODULE_PATH|$MODULE_PATH|g" \
        -e "s|APP_DESCRIPTION|$APP_DESCRIPTION|g" \
        -e "s|YEAR|$YEAR|g" \
        "$file"
    rm -- "$file.bak"
done

# Rename cmd/APP_NAME to cmd/<app-name>
if [ -d "cmd/APP_NAME" ]; then
    mv "cmd/APP_NAME" "cmd/$APP_NAME"
fi

rm -- .github/workflows/template.yml "$0"

# GitHub copies a template's files but not its settings.
if ./repo-settings.sh --apply "$GITHUB_OWNER/$APP_NAME"; then
    rm -- repo-settings.sh
else
    echo ""
    echo "Could not set auto-merge and required checks on $GITHUB_OWNER/$APP_NAME."
    echo "Once the repo is on GitHub, run this and then delete the script:"
    echo "  ./repo-settings.sh --apply $GITHUB_OWNER/$APP_NAME"
    echo ""
fi

echo "Done. Next steps:"
echo "  1. Add a secret to the repo (Settings → Secrets and variables → Actions):"
echo ""
echo "       HOMEBREW_TAP_GITHUB_TOKEN  (CLI tools only)"
echo "         Fine-grained token — repo: homebrew-tap only"
echo "         Permission: Contents → Read and write"
echo ""
echo "  2. Start coding in cmd/$APP_NAME/main.go"
echo "  3. Commit with conventional commits (feat:, fix:) to trigger auto-versioning"
echo ""
echo "  Web app scaffold included (chi + Svelte/Vite frontend embedded via go:embed):"
echo "    - Run 'just web-dev' for the frontend dev server, 'just build' builds both."
echo "    - Not building a web app? Delete web/, internal/server/, and revert"
echo "      cmd/$APP_NAME/main.go to a plain func main() {}."
echo "    - Don't need persistence? Delete internal/db/ and the modernc.org/sqlite"
echo "      require in go.mod, then run 'go mod tidy'."

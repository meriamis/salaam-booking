#!/usr/bin/env bash
# deploy-fix.sh — diagnose + force GitHub Pages redeploy + verify
# Usage: bash deploy-fix.sh

set -uo pipefail

REPO_DIR="$HOME/maryam/version2/salaam-booking"
REPO_SLUG="meriamis/salaam-booking"
PAGES_URL="https://meriamis.github.io/salaam-booking/"
BRANCH="main"

cd "$REPO_DIR" || { echo "❌ Repo dir not found: $REPO_DIR"; exit 1; }

echo "════════════════════════════════════════════════════════"
echo " 1. LOCAL GIT STATE"
echo "════════════════════════════════════════════════════════"
git status -sb
echo "--- last 5 commits ---"
git log --oneline -5
echo "--- local HEAD ---"
LOCAL_HEAD=$(git rev-parse HEAD)
echo "$LOCAL_HEAD"
echo "--- remote HEAD ---"
git fetch origin "$BRANCH" --quiet
REMOTE_HEAD=$(git rev-parse "origin/$BRANCH")
echo "$REMOTE_HEAD"

if [ "$LOCAL_HEAD" != "$REMOTE_HEAD" ]; then
  echo "⚠️  Local and remote differ — pushing..."
  git push origin "$BRANCH" || { echo "❌ push failed (resolve conflicts first)"; exit 1; }
  REMOTE_HEAD=$(git rev-parse "origin/$BRANCH")
fi

echo
echo "════════════════════════════════════════════════════════"
echo " 2. FORCE A PAGES REBUILD (empty commit)"
echo "════════════════════════════════════════════════════════"
git commit --allow-empty -m "Trigger Pages rebuild $(date -u +%Y-%m-%dT%H:%M:%SZ)" || true
git push origin "$BRANCH" || { echo "❌ push failed"; exit 1; }
echo "✅ Pushed empty commit to trigger build"

echo
echo "════════════════════════════════════════════════════════"
echo " 3. SWITCH PAGES TO GITHUB ACTIONS (reliable deployer)"
echo "════════════════════════════════════════════════════════"
WORKFLOW_DIR=".github/workflows"
WORKFLOW_FILE="$WORKFLOW_DIR/deploy.yml"

mkdir -p "$WORKFLOW_DIR"
cat > "$WORKFLOW_FILE" <<'YAML'
name: Deploy to GitHub Pages
on:
  push:
    branches: ["main"]
  workflow_dispatch:
permissions:
  contents: read
  pages: write
  id-token: write
concurrency:
  group: "pages"
  cancel-in-progress: false
jobs:
  deploy:
    environment:
      name: github-pages
      url: ${{ steps.deployment.outputs.page_url }}
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/configure-pages@v5
      - uses: actions/upload-pages-artifact@v3
        with:
          path: '.'
      - id: deployment
        uses: actions/deploy-pages@v4
YAML

git add "$WORKFLOW_FILE"
if git diff --cached --quiet; then
  echo "ℹ️  Workflow already committed — skipping"
else
  git commit -m "Use GitHub Actions for Pages deploy"
  git push origin "$BRANCH" || { echo "❌ push failed"; exit 1; }
  echo "✅ Workflow pushed"
fi

echo
echo "════════════════════════════════════════════════════════"
echo " 4. WAIT FOR PAGES BUILD + VERIFY CONTENT"
echo "════════════════════════════════════════════════════════"
echo "Waiting 90s for GitHub Pages to build..."
sleep 90

for i in 1 2 3 4 5 6; do
  echo "--- verification attempt $i ---"
  curl -s -H 'Cache-Control: no-cache' "${PAGES_URL}?v=$(date +%s)" -o /tmp/deployed.html
  if diff -q <(sed 's/[[:space:]]*$//' index.html) <(sed 's/[[:space:]]*$//' /tmp/deployed.html) >/dev/null 2>&1; then
    echo "✅ DEPLOYED == LOCAL — live site matches working tree"
    exit 0
  else
    echo "❌ still stale — diff summary:"
    diff <(sed 's/[[:space:]]*$//' index.html) <(sed 's/[[:space:]]*$//' /tmp/deployed.html) | head -20
    echo "Waiting 60s more..."
    sleep 60
  fi
done

echo
echo "════════════════════════════════════════════════════════"
echo " STILL STALE AFTER ~7 MINUTES — manual steps needed"
echo "════════════════════════════════════════════════════════"
cat <<'EOF'
1. Open https://github.com/meriamis/salaam-booking/actions
   → look at the latest "Deploy to GitHub Pages" run
   → if red ❌, click it and read the error
2. Open https://github.com/meriamis/salaam-booking/settings/pages
   → confirm Source = "GitHub Actions"
   → if it's still "Deploy from a branch", switch it to "GitHub Actions"
3. Then re-run the workflow from the Actions tab ("Re-run all jobs")
4. Hard-refresh the browser (Ctrl+Shift+R) — CDN cache can lag 10–30 min
EOF
exit 1

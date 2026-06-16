#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PUBSPEC="$REPO_ROOT/pubspec.yaml"
FLAKE="$REPO_ROOT/flake.nix"
LINUX_TARBALL="$REPO_ROOT/dl_shareit-linux-x64.tar.gz"
LINUX_BUNDLE="$REPO_ROOT/build/linux/x64/release/bundle"
ANDROID_APK_SRC="$REPO_ROOT/build/app/outputs/flutter-apk/app-release.apk"

BUILD_LINUX=true
BUILD_ANDROID=true

usage() {
  cat <<EOF
Usage: $0 <version> [options]

  version         semver string, e.g. 1.2.0

Options:
  --linux-only    Build only the Linux bundle
  --android-only  Build only the Android APK
  --no-linux      Skip Linux build
  --no-android    Skip Android build
  -h, --help      Show this help
EOF
  exit 1
}

# ── args ─────────────────────────────────────────────────────────────────────
[[ $# -ge 1 ]] || usage
VERSION="$1"; shift
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "error: version must be X.Y.Z"; exit 1; }
TAG="v$VERSION"

for arg in "$@"; do
  case "$arg" in
    --linux-only)   BUILD_ANDROID=false ;;
    --android-only) BUILD_LINUX=false ;;
    --no-linux)     BUILD_LINUX=false ;;
    --no-android)   BUILD_ANDROID=false ;;
    -h|--help)      usage ;;
    *) echo "error: unknown option: $arg"; usage ;;
  esac
done

# ── guard: clean tree ─────────────────────────────────────────────────────────
cd "$REPO_ROOT"
if [[ -n "$(git status --porcelain)" ]]; then
  echo "error: working tree is dirty — commit or stash changes first"
  git status --short
  exit 1
fi

if git rev-parse "$TAG" &>/dev/null; then
  echo "error: tag $TAG already exists"
  exit 1
fi

echo "==> Releasing $TAG (linux=$BUILD_LINUX, android=$BUILD_ANDROID)"

# ── 1. bump versions ──────────────────────────────────────────────────────────
echo "--> Updating pubspec.yaml"
sed -i "s/^version: .*/version: ${VERSION}+1/" "$PUBSPEC"

if $BUILD_LINUX; then
  echo "--> Updating flake.nix"
  sed -i "s/version = \"[^\"]*\";/version = \"${VERSION}\";/" "$FLAKE"
fi

# ── 2. builds ─────────────────────────────────────────────────────────────────
if $BUILD_LINUX; then
  echo "--> Building Linux release"
  nix develop -c flutter build linux --release
  echo "--> Packaging $LINUX_TARBALL"
  tar -czf "$LINUX_TARBALL" -C "$LINUX_BUNDLE" .
fi

if $BUILD_ANDROID; then
  echo "--> Building Android APK release"
  nix develop -c flutter build apk --release
  APK_DEST="$REPO_ROOT/dl_shareit-${VERSION}.apk"
  cp "$ANDROID_APK_SRC" "$APK_DEST"
  echo "--> APK: $APK_DEST"
fi

# ── 3. commit + tag ───────────────────────────────────────────────────────────
echo "--> Staging release files"
git add "$PUBSPEC"
$BUILD_LINUX && git add "$FLAKE" "$LINUX_TARBALL"
$BUILD_ANDROID && git add "$APK_DEST"

echo "--> Committing"
git commit -m "chore: release $TAG"

echo "--> Tagging $TAG"
git tag -a "$TAG" -m "Release $TAG"

echo ""
echo "Done! To publish:"
echo "  git push && git push origin $TAG"

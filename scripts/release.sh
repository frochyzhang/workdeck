#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REPO="frochyzhang/workdeck"

usage() {
  cat <<EOF
用法:
  ./scripts/release.sh <版本号> [更新说明] [--publish] [--install]

示例:
  # 仅本地打包 dist/WorkDeck-1.1.4.zip、.sha256 和 latest.json（不覆盖本机已安装版本，便于测试应用内更新）
  ./scripts/release.sh 1.1.4 "修复更新替换速度"

  # 打包并发布到 GitHub Releases（不覆盖本机 /Applications/WorkDeck.app，方便直接点应用内检查更新体验升级）
  ./scripts/release.sh 1.1.4 "修复更新替换速度" --publish

  # 打包、发布并同时安装到本机 /Applications/WorkDeck.app
  ./scripts/release.sh 1.1.4 "修复更新替换速度" --publish --install
EOF
}

if [[ $# -lt 1 || "$1" == "-h" || "$1" == "--help" ]]; then
  usage
  exit 0
fi

VERSION="${1#v}"
shift
NOTES=""
PUBLISH=false
INSTALL=false

for arg in "$@"; do
  if [[ "$arg" == "--publish" ]]; then
    PUBLISH=true
  elif [[ "$arg" == "--install" ]]; then
    INSTALL=true
  elif [[ -z "$NOTES" ]]; then
    NOTES="$arg"
  fi
done

if [[ -z "$NOTES" ]]; then
  NOTES="WorkDeck v${VERSION} 更新发布"
fi

echo "==> 1/4 更新 VERSION -> $VERSION"
echo "$VERSION" > "$ROOT_DIR/VERSION"

if [[ "$INSTALL" == true ]]; then
  echo "==> 2/4 编译、签名并安装 WorkDeck.app"
  WORKDECK_VERSION="$VERSION" "$ROOT_DIR/scripts/bundle.sh" --install
else
  echo "==> 2/4 编译并签名 dist/WorkDeck.app（不覆盖本机 /Applications/WorkDeck.app）"
  WORKDECK_VERSION="$VERSION" "$ROOT_DIR/scripts/bundle.sh"
fi

ZIP_NAME="WorkDeck-${VERSION}.zip"
ZIP_PATH="$ROOT_DIR/dist/$ZIP_NAME"
SHA_PATH="$ROOT_DIR/dist/${ZIP_NAME}.sha256"
MANIFEST_PATH="$ROOT_DIR/dist/latest.json"

echo "==> 3/4 使用 ditto 打包 $ZIP_NAME 并生成 SHA-256 与 latest.json"
rm -f "$ZIP_PATH" "$SHA_PATH" "$MANIFEST_PATH"
ditto -c -k --keepParent "$ROOT_DIR/dist/WorkDeck.app" "$ZIP_PATH"
(cd "$ROOT_DIR/dist" && shasum -a 256 "$ZIP_NAME" > "${ZIP_NAME}.sha256")

SHA256_VAL="$(awk '{print $1}' "$SHA_PATH")"
ZIP_SIZE="$(stat -f%z "$ZIP_PATH")"
PUB_TIME="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

python3 - "$VERSION" "$NOTES" "$REPO" "$ZIP_NAME" "$ZIP_SIZE" "$SHA256_VAL" "$PUB_TIME" "$MANIFEST_PATH" <<'PY'
import json, sys
ver, notes, repo, zip_name, size, sha256, pub_time, out_path = sys.argv[1:]
tag = f"v{ver}"
payload = {
    "tag_name": tag,
    "version": ver,
    "title": f"WorkDeck {tag}",
    "notes": notes,
    "published_at": pub_time,
    "html_url": f"https://github.com/{repo}/releases/tag/{tag}",
    "asset_name": zip_name,
    "download_url": f"https://github.com/{repo}/releases/download/{tag}/{zip_name}",
    "size": int(size),
    "sha256": sha256,
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(payload, f, ensure_ascii=False, indent=2)
PY

echo "    安装包:   $ZIP_PATH ($(du -h "$ZIP_PATH" | awk '{print $1}'))"
echo "    SHA256:   $SHA256_VAL"
echo "    Manifest: $MANIFEST_PATH"

if [[ "$PUBLISH" == true ]]; then
  if ! command -v gh >/dev/null 2>&1; then
    echo "ERROR: 未找到 gh CLI，请先安装 brew install gh && gh auth login" >&2
    exit 1
  fi
  echo "==> 4/4 发布 GitHub Release v${VERSION} 到 $REPO..."
  gh release create "v${VERSION}" \
    "$ZIP_PATH" "$SHA_PATH" "$MANIFEST_PATH" \
    --repo "$REPO" \
    --title "WorkDeck v${VERSION}" \
    --notes "$NOTES"
  echo "✅ 已发布: https://github.com/$REPO/releases/tag/v${VERSION}"
else
  echo "==> 4/4 本地打包完成！如需发布到 GitHub Releases，可执行："
  echo "    gh release create v${VERSION} \"$ZIP_PATH\" \"$SHA_PATH\" \"$MANIFEST_PATH\" --repo $REPO --title \"WorkDeck v${VERSION}\" --notes \"$NOTES\""
fi

#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="AgentTokenHUD"
VERSION="${VERSION:-1.0.0}"
OUT_DIR="${ROOT_DIR}/dist"
APP_BUNDLE="${OUT_DIR}/${APP_NAME}.app"
DMG_NAME="${APP_NAME}-${VERSION}-arm64.dmg"
ZIP_NAME="${APP_NAME}-${VERSION}-arm64.zip"
DMG_PATH="${OUT_DIR}/${DMG_NAME}"
ZIP_PATH="${OUT_DIR}/${ZIP_NAME}"
CHECKSUM_PATH="${OUT_DIR}/SHA256SUMS.txt"

cd "${ROOT_DIR}"

# 1. Build & ad-hoc sign the arm64 .app bundle
VERSION="${VERSION}" "${ROOT_DIR}/scripts/bundle.sh"

# 2. Prepare clean DMG staging directory
STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/${APP_NAME}-dmg-stage.XXXXXX")"
trap 'rm -rf "${STAGE_DIR}"' EXIT

cp -R "${APP_BUNDLE}" "${STAGE_DIR}/${APP_NAME}.app"
ln -s /Applications "${STAGE_DIR}/Applications"

cat > "${STAGE_DIR}/首次打开说明.txt" <<EOF
AgentTokenHUD v${VERSION} (Apple Silicon / arm64)

【安装方式】
将 AgentTokenHUD.app 拖入右侧 Applications（应用程序）文件夹即可。

【首次打开提示处理（开源免费自签名版）】
由于本开源项目未购买付费 Apple 开发者公证证书，从网络下载后首次打开可能会收到 macOS 的安全提示。
请任选以下一种方式放行（仅首次需要）：

方式一（图形界面）：
1. 双击打开 AgentTokenHUD.app，弹出安全提示后点击「完成/好」。
2. 打开「系统设置 → 隐私与安全性」，滑到底部点击「仍要打开」。

方式二（终端一行命令）：
xattr -cr /Applications/AgentTokenHUD.app
EOF

# 3. Create compressed read-only DMG (UDZO)
echo "==> Creating DMG installer: ${DMG_PATH}..."
rm -f "${DMG_PATH}"
hdiutil create \
    -volname "${APP_NAME} ${VERSION}" \
    -srcfolder "${STAGE_DIR}" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "${DMG_PATH}"

# 4. Create ZIP archive (preserving macOS resource forks & signatures)
echo "==> Creating ZIP archive: ${ZIP_PATH}..."
rm -f "${ZIP_PATH}"
ditto -c -k --sequesterRsrc --keepParent "${APP_BUNDLE}" "${ZIP_PATH}"

# 5. Generate SHA256 checksums
echo "==> Writing SHA256 checksums: ${CHECKSUM_PATH}..."
(
    cd "${OUT_DIR}"
    shasum -a 256 "${DMG_NAME}" "${ZIP_NAME}" > "${CHECKSUM_PATH}"
)

echo ""
echo "==> Release artifacts ready (v${VERSION}, arm64):"
ls -lh "${DMG_PATH}" "${ZIP_PATH}" "${CHECKSUM_PATH}"
echo ""
cat "${CHECKSUM_PATH}"

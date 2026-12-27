#!/bin/zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_APP="$PROJECT_DIR/build/AutoNet.app"
RELEASE_DIR="$PROJECT_DIR/release"
STAGING_DIR="$PROJECT_DIR/build/dmg_staging"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PROJECT_DIR/Info.plist")

"$PROJECT_DIR/build.sh"
"$BUILD_APP/Contents/MacOS/AutoNet" --self-test
codesign --verify --deep --strict "$BUILD_APP"

rm -rf "$RELEASE_DIR" "$STAGING_DIR"
mkdir -p "$RELEASE_DIR" "$STAGING_DIR"

ditto "$BUILD_APP" "$STAGING_DIR/AutoNet.app"
ln -s /Applications "$STAGING_DIR/Applications"

cat <<'EOF' > "$STAGING_DIR/首次打开说明.txt"
AutoNet 安装与首次打开说明
============================

1. 把 AutoNet.app 拖进右侧的 Applications（应用程序）文件夹即可安装。
2. 首次打开提示（因为目前是个人独立开发免费试用版，暂未购买苹果年费证书）：
   - 方式 A：在「应用程序」里右键点击 AutoNet → 选择「打开」→ 再点「打开」；
   - 方式 B：如果系统提示“已损坏”或“无法验证开发者”，打开「终端」粘贴下面这行回车，即可正常打开：

     xattr -cr /Applications/AutoNet.app

3. 打开后填一次校园网账号密码，密码仅加密保存在你自己的 macOS 系统钥匙串中，不上传任何服务器。
4. 关闭主窗口后 AutoNet 会自动释放界面内存，静默留在屏幕右上角菜单栏帮你守护网络。
EOF

DMG_PATH="$RELEASE_DIR/AutoNet-${VERSION}-macOS-Universal.dmg"
ZIP_PATH="$RELEASE_DIR/AutoNet-${VERSION}-macOS-Universal.zip"

hdiutil create -volname "AutoNet ${VERSION}" -srcfolder "$STAGING_DIR" -ov -format UDZO "$DMG_PATH"
ditto -c -k --sequesterRsrc --keepParent "$BUILD_APP" "$ZIP_PATH"

rm -rf "$STAGING_DIR"

echo "=== Release Artifacts ==="
ls -lh "$RELEASE_DIR"
lipo -info "$BUILD_APP/Contents/MacOS/AutoNet"

#!/bin/sh

TARGET_VER="0.47.086"
BASE_URL="https://raw.githubusercontent.com/oxxconfig/openclash-ui/main"
LUCI_DIR="/usr/lib/lua/luci"

# 提取当前安装的 luci-app-openclash 版本号（兼容 opkg 与 apk）
if command -v opkg >/dev/null 2>&1; then
    CURRENT_VER=$(opkg list-installed luci-app-openclash 2>/dev/null | awk '{print $3}')
elif command -v apk >/dev/null 2>&1; then
    CURRENT_VER=$(apk info -e luci-app-openclash 2>/dev/null | sed 's/^luci-app-openclash-//')
fi

# 版本校验（支持通过 FORCE=1 强制跳过校验）
if [ -z "$CURRENT_VER" ]; then
    echo "[终止] 未检测到已安装的 luci-app-openclash，脚本退出。"
    exit 1
fi

if [ "$CURRENT_VER" != "$TARGET_VER" ] && [ "$FORCE" != "1" ]; then
    echo "[终止] 版本不匹配！当前版本: $CURRENT_VER，脚本适配版本: $TARGET_VER"
    echo "为避免界面错乱或 LuCI 报错，已跳过覆盖。如需强行执行请使用 FORCE=1。"
    exit 1
fi

echo "[校验通过] 当前 OpenClash 版本: $CURRENT_VER，开始同步精简界面..."

# 列出所有需要同步的相对路径
FILES="
model/cbi/openclash/client.lua
model/cbi/openclash/config.lua
view/openclash/developer.htm
view/openclash/status.htm
view/openclash/update.htm
view/openclash/upload.htm
"

for rel_path in $FILES; do
    TARGET_FILE="$LUCI_DIR/$rel_path"
    TMP_FILE="/tmp/$(basename "$rel_path").tmp"

    mkdir -p "$(dirname "$TARGET_FILE")"

    # 首次运行时备份官方原文件（.orig），后续更新不覆盖原始备份
    if [ -f "$TARGET_FILE" ] && [ ! -f "$TARGET_FILE.orig" ]; then
        cp "$TARGET_FILE" "$TARGET_FILE.orig"
        echo "[备份] 已保存原文件: $rel_path.orig"
    fi

    # 下载并校验非空后再替换
    curl -fsSL "$BASE_URL/$rel_path" -o "$TMP_FILE"
    if [ $? -eq 0 ] && [ -s "$TMP_FILE" ]; then
        mv "$TMP_FILE" "$TARGET_FILE"
        echo "[成功] 已更新 $rel_path"
    else
        rm -f "$TMP_FILE"
        echo "[失败] 下载 $rel_path 失败，已跳过"
    fi
done

# 清理 LuCI 缓存
rm -rf /tmp/luci-indexcache /tmp/luci-modulecache/*
echo "全部完成！请在浏览器中按 Ctrl + F5 强制刷新页面。"

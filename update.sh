#!/bin/sh

BASE_URL="https://raw.githubusercontent.com/oxxconfig/openclash-ui/main"
LUCI_DIR="/usr/lib/lua/luci"

# 列出所有需要同步的相对路径（对应仓库目录与 /usr/lib/lua/luci/ 下的路径）
FILES="
model/cbi/openclash/client.lua
model/cbi/openclash/config.lua
view/openclash/developer.htm
view/openclash/status.htm
view/openclash/update.htm
view/openclash/upload.htm
"

echo "开始更新 OpenClash 精简界面..."

for rel_path in $FILES; do
    TARGET_FILE="$LUCI_DIR/$rel_path"
    TMP_FILE="/tmp/$(basename "$rel_path").tmp"

    # 确保目标目录存在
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

# 清理 LuCI 缓存（Lua 字节码与视图缓存必须清理才会生效）
rm -rf /tmp/luci-indexcache /tmp/luci-modulecache/*
echo "全部完成！请在浏览器中按 Ctrl + F5 强制刷新页面。"

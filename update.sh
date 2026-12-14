#!/bin/sh

REPO_URL="https://raw.githubusercontent.com/oxxconfig/openclash-ui/main"
LUCI_DIR="/usr/lib/lua/luci"

# 1. 提取当前安装的 luci-app-openclash 版本号（兼容 opkg 与 apk）
if command -v opkg >/dev/null 2>&1; then
    CURRENT_VER=$(opkg list-installed luci-app-openclash 2>/dev/null | awk '{print $3}')
elif command -v apk >/dev/null 2>&1; then
    CURRENT_VER=$(apk info -e luci-app-openclash 2>/dev/null | sed 's/^luci-app-openclash-//')
fi

# 支持通过 VER=0.47.086 手动指定拉取特定版本目录
TARGET_VER="${VER:-$CURRENT_VER}"

if [ -z "$TARGET_VER" ]; then
    echo "[终止] 未检测到已安装的 luci-app-openclash，脚本退出。"
    exit 1
fi

BASE_URL="$REPO_URL/$TARGET_VER"

# 2. 探测远程仓库是否存在该版本的适配目录（以 status.htm 作为探针）
HTTP_CODE=$(curl -s --tlsv1.2 -o /dev/null -w "%{http_code}" "$BASE_URL/view/openclash/status.htm")
if [ "$HTTP_CODE" != "200" ]; then
    echo "[终止] 仓库中尚未适配版本 $TARGET_VER (HTTP $HTTP_CODE)，未执行任何修改。"
    exit 1
fi

echo "[识别成功] 当前 OpenClash 版本: $TARGET_VER，开始同步对应精简文件..."

REQUIRED_FILES="
model/cbi/openclash/client.lua
model/cbi/openclash/config.lua
view/openclash/developer.htm
view/openclash/status.htm
view/openclash/update.htm
view/openclash/upload.htm
"

OPTIONAL_FILES="
controller/openclash.lua
openclash.lua
"

sync_file() {
    rel_path="$1"
    is_optional="$2"
    TARGET_FILE="$LUCI_DIR/$rel_path"
    TMP_FILE="/tmp/$(basename "$rel_path").$$.tmp"

    if curl -fsSL --tlsv1.2 "$BASE_URL/$rel_path" -o "$TMP_FILE" && [ -s "$TMP_FILE" ]; then
        mkdir -p "$(dirname "$TARGET_FILE")"

        # 首次备份原文件为 .orig
        if [ -f "$TARGET_FILE" ] && [ ! -f "$TARGET_FILE.orig" ]; then
            cp "$TARGET_FILE" "$TARGET_FILE.orig"
            echo "[备份] 已保存原文件: $rel_path.orig"
        fi

        mv "$TMP_FILE" "$TARGET_FILE"
        echo "[成功] 已更新 $rel_path"
    else
        rm -f "$TMP_FILE"
        if [ "$is_optional" = "1" ]; then
            echo "[跳过] 当前版本未包含可选文件 $rel_path，已跳过"
        else
            echo "[失败] 下载 $rel_path 失败，已跳过"
        fi
    fi
}

# 3. 同步必选文件（6个）与可选文件
for rel_path in $REQUIRED_FILES; do
    sync_file "$rel_path" "0"
done

for rel_path in $OPTIONAL_FILES; do
    sync_file "$rel_path" "1"
done

# 4. 清理 LuCI 缓存
rm -rf /tmp/luci-indexcache /tmp/luci-modulecache/*
echo "全部完成！请在浏览器中按 Ctrl + F5 强制刷新页面。"

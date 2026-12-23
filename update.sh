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

# 非 LUCI_DIR 下的额外文件，格式: "远端相对路径|本地完整路径"
REQUIRED_EXTRA="
etc/init.d/openclash|/etc/init.d/openclash
"

OPTIONAL_EXTRA="
"

apply_target_perms() {
    target_file="$1"

    # 若为符号链接，则对实际目标文件赋权（避免 chmod 仅改链接本身或失败）
    real_target="$target_file"
    if [ -L "$target_file" ]; then
        resolved=$(readlink -f "$target_file" 2>/dev/null || true)
        [ -n "$resolved" ] && real_target="$resolved"
    fi

    case "$target_file" in
        /etc/init.d/*)
            chmod 755 "$real_target"
            echo "[权限] 已设置 755: $real_target"
            ;;
        *.sh)
            chmod 755 "$real_target"
            echo "[权限] 已设置 755: $real_target"
            ;;
    esac
}

sync_file() {
    remote_rel="$1"
    is_optional="$2"
    target_file="${3:-$LUCI_DIR/$remote_rel}"
    tmp_file="/tmp/$(basename "$remote_rel").$$.tmp"

    if curl -fsSL --tlsv1.2 "$BASE_URL/$remote_rel" -o "$tmp_file" && [ -s "$tmp_file" ]; then
        # 去除可能误带的 Windows CRLF 换行符（仅针对文本/脚本类按需处理，这里保持安全）
        mkdir -p "$(dirname "$target_file")"

        # 首次备份原文件为 .orig
        if [ -f "$target_file" ] && [ ! -f "$target_file.orig" ]; then
            cp "$target_file" "$target_file.orig"
            echo "[备份] 已保存原文件: $target_file.orig"
        fi

        mv "$tmp_file" "$target_file"
        apply_target_perms "$target_file"

        echo "[成功] 已更新 $target_file"
    else
        rm -f "$tmp_file"
        if [ "$is_optional" = "1" ]; then
            echo "[跳过] 当前版本未包含可选文件 $remote_rel，已跳过"
        else
            echo "[失败] 下载 $remote_rel 失败，已跳过"
        fi
    fi
}

# 3. 同步必选文件（LuCI 目录 + 额外必选路径）
for rel_path in $REQUIRED_FILES; do
    rel_path=$(printf '%s' "$rel_path" | tr -d '\r')
    [ -n "$rel_path" ] && sync_file "$rel_path" "0" "$LUCI_DIR/$rel_path"
done

for entry in $REQUIRED_EXTRA; do
    entry=$(printf '%s' "$entry" | tr -d '\r')
    [ -z "$entry" ] && continue
    remote_rel="${entry%%|*}"
    local_path="${entry##*|}"
    sync_file "$remote_rel" "0" "$local_path"
done

# 4. 同步可选文件（LuCI 目录 + 额外可选路径）
for rel_path in $OPTIONAL_FILES; do
    rel_path=$(printf '%s' "$rel_path" | tr -d '\r')
    [ -n "$rel_path" ] && sync_file "$rel_path" "1" "$LUCI_DIR/$rel_path"
done

for entry in $OPTIONAL_EXTRA; do
    entry=$(printf '%s' "$entry" | tr -d '\r')
    [ -z "$entry" ] && continue
    remote_rel="${entry%%|*}"
    local_path="${entry##*|}"
    sync_file "$remote_rel" "1" "$local_path"
done

# 5. 清理 LuCI 缓存与 init 脚本权限兜底
rm -rf /tmp/luci-indexcache /tmp/luci-modulecache/*
if [ -e /etc/init.d/openclash ]; then
    apply_target_perms "/etc/init.d/openclash"
fi

echo "全部完成！请在浏览器中按 Ctrl + F5 强制刷新页面。"

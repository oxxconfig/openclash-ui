#!/bin/sh
set -u

TAG="${TAG:-v0.47.086}"
TARGET_VER="${TARGET_VER:-${TAG#v}}"
API_URL="https://api.github.com/repos/vernesong/OpenClash/releases/tags/${TAG}"
META_FILE="/tmp/openclash_${TAG}_release.json"

UI_REPO_URL="https://raw.githubusercontent.com/oxxconfig/openclash-ui/main"
LUCI_DIR="/usr/lib/lua/luci"

MODE="${1:-auto}"
OPT2="${2:-}"
FORCE_DOWNGRADE="${FORCE_DOWNGRADE:-0}"

if [ "$OPT2" = "--force-downgrade" ] || [ "$MODE" = "--force-downgrade" ]; then
    FORCE_DOWNGRADE="1"
    [ "$MODE" = "--force-downgrade" ] && MODE="auto"
fi

log() {
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1"
}

warn() {
    printf '[%s] [WARN] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >&2
}

die() {
    printf '[%s] [ERROR] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >&2
    exit 1
}

cleanup_tmp() {
    rm -f "$META_FILE" "/tmp/openclash_${TAG}.ipk" "/tmp/openclash_${TAG}.apk" /tmp/*.$$.tmp
}

detect_pkg_mgr() {
    if command -v apk >/dev/null 2>&1; then
        printf 'apk\n'
    elif command -v opkg >/dev/null 2>&1; then
        printf 'opkg\n'
    else
        die "未检测到 opkg 或 apk 包管理器"
    fi
}

detect_fw_mode() {
    if command -v fw4 >/dev/null 2>&1 || command -v nft >/dev/null 2>&1; then
        printf 'nftables\n'
    else
        printf 'iptables\n'
    fi
}

detect_arch() {
    pkg_mgr="$1"
    raw_arch=""

    if [ "$pkg_mgr" = "opkg" ] && command -v opkg >/dev/null 2>&1; then
        raw_arch="$(opkg print-architecture 2>/dev/null | awk '
            $2 != "all" && $2 != "noarch" {
                if ($3 >= max) { max = $3; arch = $2 }
            }
            END { print arch }
        ')"
    elif [ "$pkg_mgr" = "apk" ] && command -v apk >/dev/null 2>&1; then
        raw_arch="$(apk --print-arch 2>/dev/null | head -n 1)"
    fi

    if [ -z "$raw_arch" ] && [ -r /etc/openwrt_release ]; then
        raw_arch="$(. /etc/openwrt_release 2>/dev/null; printf '%s' "${DISTRIB_ARCH:-}")"
    fi

    [ -z "$raw_arch" ] && raw_arch="$(uname -m 2>/dev/null || true)"
    arch_lc="$(printf '%s' "$raw_arch" | tr '[:upper:]' '[:lower:]')"

    case "$arch_lc" in
        *aarch64* | *arm64* | *armv8*)
            printf 'aarch64\n'
            ;;
        *x86_64* | *amd64*)
            printf 'x86_64\n'
            ;;
        *armv7* | *armhf* | *arm_cortex*)
            printf 'armv7\n'
            ;;
        *mipsel* | *mips32el* | *24kc_mipsel*)
            printf 'mipsel\n'
            ;;
        *mips64*)
            printf 'mips64\n'
            ;;
        *mips*)
            printf 'mips\n'
            ;;
        *i386* | *i686* | *x86*)
            printf 'x86\n'
            ;;
        *)
            printf 'all\n'
            ;;
    esac
}

arch_regex() {
    arch_fam="$1"
    case "$arch_fam" in
        aarch64)
            printf '(aarch64|arm64|armv8)'
            ;;
        x86_64)
            printf '(x86_64|amd64)'
            ;;
        armv7)
            printf '(armv7|armhf|cortex)'
            ;;
        mipsel)
            printf '(mipsel|mips32el)'
            ;;
        mips64)
            printf 'mips64'
            ;;
        mips)
            printf 'mips([^el64]|$)'
            ;;
        x86)
            printf '(i386|i686|x86_32)'
            ;;
        *)
            printf '.*'
            ;;
    esac
}

get_installed_ver() {
    pkg_mgr="$1"
    if [ "$pkg_mgr" = "opkg" ]; then
        opkg list-installed 2>/dev/null | awk '/^luci-app-openclash / {print $3; exit}'
    else
        apk info -v luci-app-openclash 2>/dev/null | sed -n 's/^luci-app-openclash-//p' | head -n 1
    fi
}

ver_gt() {
    v1="$1"
    v2="$2"
    [ -n "$v1" ] && [ -n "$v2" ] || return 1
    [ "$v1" = "$v2" ] && return 1

    old_ifs="$IFS"
    IFS='.'
    set -- $v1
    a1="${1:-0}"; a2="${2:-0}"; a3="${3:-0}"
    set -- $v2
    b1="${1:-0}"; b2="${2:-0}"; b3="${3:-0}"
    IFS="$old_ifs"

    a1="$(printf '%s' "$a1" | tr -cd '0-9')"; [ -z "$a1" ] && a1=0
    a2="$(printf '%s' "$a2" | tr -cd '0-9')"; [ -z "$a2" ] && a2=0
    a3="$(printf '%s' "$a3" | tr -cd '0-9')"; [ -z "$a3" ] && a3=0
    b1="$(printf '%s' "$b1" | tr -cd '0-9')"; [ -z "$b1" ] && b1=0
    b2="$(printf '%s' "$b2" | tr -cd '0-9')"; [ -z "$b2" ] && b2=0
    b3="$(printf '%s' "$b3" | tr -cd '0-9')"; [ -z "$b3" ] && b3=0

    if [ "$a1" -ne "$b1" ]; then
        [ "$a1" -gt "$b1" ] && return 0 || return 1
    fi
    if [ "$a2" -ne "$b2" ]; then
        [ "$a2" -gt "$b2" ] && return 0 || return 1
    fi
    if [ "$a3" -ne "$b3" ]; then
        [ "$a3" -gt "$b3" ] && return 0 || return 1
    fi
    return 1
}

install_deps() {
    pkg_mgr="$1"
    fw_mode="$2"

    if [ "$pkg_mgr" = "opkg" ]; then
        log "更新 opkg 软件源并安装依赖 (${fw_mode})..."
        opkg update || die "opkg update 失败"
        if [ "$fw_mode" = "nftables" ]; then
            opkg install bash dnsmasq-full curl ca-bundle ip-full ruby ruby-yaml kmod-tun kmod-inet-diag unzip kmod-nft-tproxy luci-compat || die "依赖安装失败"
        else
            opkg install bash iptables dnsmasq-full curl ca-bundle ipset ip-full iptables-mod-tproxy iptables-mod-extra ruby ruby-yaml kmod-tun kmod-inet-diag unzip luci-compat || die "依赖安装失败"
        fi
    else
        log "更新 apk 软件源并安装依赖 (${fw_mode})..."
        apk update || die "apk update 失败"
        if [ "$fw_mode" = "nftables" ]; then
            apk add bash dnsmasq-full curl ca-bundle ip-full ruby ruby-yaml kmod-tun kmod-inet-diag unzip kmod-nft-tproxy luci-compat || die "依赖安装失败"
        else
            apk add bash iptables dnsmasq-full curl ca-bundle ipset ip-full iptables-mod-tproxy iptables-mod-extra ruby ruby-yaml kmod-tun kmod-inet-diag unzip luci-compat || die "依赖安装失败"
        fi
    fi
}

select_asset_url() {
    meta_file="$1"
    ext="$2"
    arch_fam="$3"
    rx="$(arch_regex "$arch_fam")"

    all_urls="$(jsonfilter -i "$meta_file" -e '@.assets[*].browser_download_url' 2>/dev/null | grep -i "\.${ext}$" || true)"
    if [ -z "$all_urls" ]; then
        all_urls="$(sed -n 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*'"\.${ext}"'\)".*/\1/p' "$meta_file" || true)"
    fi
    [ -n "$all_urls" ] || return 1

    matched="$(printf '%s\n' "$all_urls" | grep -iE "$rx" | head -n 1 || true)"
    if [ -n "$matched" ]; then
        printf '%s\n' "$matched"
        return 0
    fi

    noarch_url="$(printf '%s\n' "$all_urls" | grep -iE '(^|[_-])(all|noarch)([_.-]|$)' | head -n 1 || true)"
    if [ -n "$noarch_url" ]; then
        printf '%s\n' "$noarch_url"
        return 0
    fi

    printf '%s\n' "$all_urls" | head -n 1
}

download_and_install() {
    pkg_mgr="$1"
    ext="$2"
    arch_fam="$3"
    pkg_path="/tmp/openclash_${TAG}.${ext}"
    cur_ver="$(get_installed_ver "$pkg_mgr")"
    downgrade_flag=0

    if [ -n "$cur_ver" ]; then
        log "当前已安装 luci-app-openclash 版本: ${cur_ver}，目标版本: ${TARGET_VER}"
        if [ "$cur_ver" = "$TARGET_VER" ]; then
            warn "当前已安装 ${TARGET_VER}，无需重复安装"
            return 0
        fi
        if ver_gt "$cur_ver" "$TARGET_VER"; then
            if [ "$FORCE_DOWNGRADE" = "1" ]; then
                warn "检测到当前版本 (${cur_ver}) 高于目标版本 (${TARGET_VER})，已启用强制降级"
                downgrade_flag=1
            elif [ -t 0 ]; then
                printf '检测到当前已安装更高版本 (%s)，是否降级到 %s？[y/N]: ' "$cur_ver" "$TARGET_VER"
                IFS= read -r ans || ans="n"
                case "$ans" in
                    y|Y|yes|YES)
                        downgrade_flag=1
                        ;;
                    *)
                        warn "已取消降级，保留当前版本 ${cur_ver}"
                        return 0
                        ;;
                esac
            else
                warn "当前已安装更高版本 (${cur_ver})，非交互模式下默认跳过降级（如需降级请加 --force-downgrade）"
                return 0
            fi
        fi
    fi

    log "获取 OpenClash ${TAG} Release 信息..."
    curl -sSL --retry 2 "$API_URL" -o "$META_FILE" || die "获取 ${TAG} Release 信息失败"
    [ -s "$META_FILE" ] || die "Release 信息为空: $META_FILE"

    download_url="$(select_asset_url "$META_FILE" "$ext" "$arch_fam" || true)"
    [ -n "$download_url" ] || die "未在 ${TAG} 资源中找到适配 (${arch_fam}) 的 .${ext} 安装包"

    log "下载安装包 (${arch_fam}): $download_url"
    curl -L --retry 2 "$download_url" -o "$pkg_path" || die "下载安装包失败"
    [ -s "$pkg_path" ] || die "下载的安装包为空: $pkg_path"

    if [ "$pkg_mgr" = "opkg" ]; then
        if [ "$downgrade_flag" -eq 1 ]; then
            log "使用 opkg 强制降级安装 $pkg_path ..."
            opkg install --force-downgrade "$pkg_path" || die "opkg 降级安装失败"
        else
            log "使用 opkg 安装 $pkg_path ..."
            opkg install "$pkg_path" || die "opkg 安装失败"
        fi
    else
        if [ "$downgrade_flag" -eq 1 ]; then
            log "使用 apk 强制降级安装 $pkg_path ..."
            apk add -q --allow-downgrade --force-overwrite --clean-protected --allow-untrusted "$pkg_path" || die "apk 降级安装失败"
        else
            log "使用 apk 安装 $pkg_path ..."
            apk add -q --force-overwrite --clean-protected --allow-untrusted "$pkg_path" || die "apk 安装失败"
        fi
    fi

    after_ver="$(get_installed_ver "$pkg_mgr")"
    log "安装后实际版本: ${after_ver:-未知}"
    if [ -n "$after_ver" ] && [ "$after_ver" != "$TARGET_VER" ]; then
        warn "实际版本仍为 ${after_ver}，未切换到 ${TARGET_VER}"
        return 1
    fi
}

sync_one_ui_file() {
    base_url="$1"
    rel_path="$2"
    is_optional="$3"
    target_file="$LUCI_DIR/$rel_path"
    tmp_file="/tmp/$(basename "$rel_path").$$.tmp"

    if curl -fsSL "$base_url/$rel_path" -o "$tmp_file" && [ -s "$tmp_file" ]; then
        mkdir -p "$(dirname "$target_file")"

        if [ -f "$target_file" ] && [ ! -f "$target_file.orig" ]; then
            cp "$target_file" "$target_file.orig"
            log "[备份] 已保存原文件: $rel_path.orig"
        fi

        mv "$tmp_file" "$target_file"
        log "[成功] 已更新 $rel_path"
    else
        rm -f "$tmp_file"
        if [ "$is_optional" = "1" ]; then
            warn "[跳过] 当前版本未包含可选文件 $rel_path，已跳过"
        else
            warn "[失败] 下载 $rel_path 失败，已跳过"
        fi
    fi
}

sync_ui_files() {
    pkg_mgr="$1"
    installed_ver="$(get_installed_ver "$pkg_mgr")"
    ui_ver="${UI_VER:-${installed_ver:-$TARGET_VER}}"
    base_url="$UI_REPO_URL/$ui_ver"

    probe_code="$(curl -s -o /dev/null -w "%{http_code}" "$base_url/view/openclash/status.htm")"
    if [ "$probe_code" != "200" ]; then
        warn "UI 仓库中尚未适配版本 ${ui_ver} (HTTP ${probe_code})，跳过精简文件同步"
        return 0
    fi

    log "识别 UI 适配版本: ${ui_ver}，开始同步精简文件（6个必选 + 2个可选）..."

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

sync_file() {
    remote_rel="$1"
    is_optional="$2"
    target_file="${3:-$LUCI_DIR/$remote_rel}"
    tmp_file="/tmp/$(basename "$remote_rel").$$.tmp"

    if curl -fsSL --tlsv1.2 "$BASE_URL/$remote_rel" -o "$tmp_file" && [ -s "$tmp_file" ]; then
        mkdir -p "$(dirname "$target_file")"

        # 首次备份原文件为 .orig
        if [ -f "$target_file" ] && [ ! -f "$target_file.orig" ]; then
            cp "$target_file" "$target_file.orig"
            echo "[备份] 已保存原文件: $target_file.orig"
        fi

        mv "$tmp_file" "$target_file"

        # init 脚本必须保留可执行权限
        case "$target_file" in
            /etc/init.d/*)
                chmod +x "$target_file"
                ;;
        esac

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
    sync_file "$rel_path" "0" "$LUCI_DIR/$rel_path"
done

for entry in $REQUIRED_EXTRA; do
    remote_rel="${entry%%|*}"
    local_path="${entry##*|}"
    sync_file "$remote_rel" "0" "$local_path"
done

# 4. 同步可选文件（LuCI 目录 + 额外可选路径）
for rel_path in $OPTIONAL_FILES; do
    sync_file "$rel_path" "1" "$LUCI_DIR/$rel_path"
done

for entry in $OPTIONAL_EXTRA; do
    remote_rel="${entry%%|*}"
    local_path="${entry##*|}"
    sync_file "$remote_rel" "1" "$local_path"
done

    log "清理 LuCI 缓存..."
    rm -rf /tmp/luci-indexcache /tmp/luci-modulecache/*
    log "全部完成！请在浏览器中按 Ctrl + F5 强制刷新页面。"
}

trap cleanup_tmp EXIT INT TERM

PKG_MGR="$(detect_pkg_mgr)"
FW_MODE="$(detect_fw_mode)"
CPU_ARCH="$(detect_arch "$PKG_MGR")"

case "$MODE" in
    auto)
        ;;
    ipk-iptables)
        PKG_MGR="opkg"
        FW_MODE="iptables"
        ;;
    apk-iptables)
        PKG_MGR="apk"
        FW_MODE="iptables"
        ;;
    ipk-nftables)
        PKG_MGR="opkg"
        FW_MODE="nftables"
        ;;
    apk-nftables)
        PKG_MGR="apk"
        FW_MODE="nftables"
        ;;
    *)
        die "不支持的参数: $MODE（可用: auto | ipk-iptables | apk-iptables | ipk-nftables | apk-nftables）"
        ;;
esac

if [ "$PKG_MGR" = "apk" ]; then
    EXT="apk"
else
    EXT="ipk"
fi

log "环境识别完成 -> 包管理器: ${PKG_MGR} | 防火墙: ${FW_MODE} | CPU架构: ${CPU_ARCH} | 目标版本: ${TAG}"

install_deps "$PKG_MGR" "$FW_MODE"
download_and_install "$PKG_MGR" "$EXT" "$CPU_ARCH"
sync_ui_files "$PKG_MGR"

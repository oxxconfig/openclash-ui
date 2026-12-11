#!/bin/sh
set -u

# OpenClash v0.47.096 一键安装脚本
# 用法：
#   sh install_oc_047096.sh [模式] [选项]
#   模式: auto | ipk-iptables | apk-iptables | ipk-nftables | apk-nftables
#   选项: --force-downgrade（当已安装版本高于 v0.47.096 时允许降级）

TAG="v0.47.096"
TARGET_VER="0.47.096"
API_URL="https://api.github.com/repos/vernesong/OpenClash/releases/tags/${TAG}"
META_FILE="/tmp/openclash_${TAG}_release.json"
MODE="${1:-auto}"
OPT2="${2:-}"
FORCE_DOWNGRADE="${FORCE_DOWNGRADE:-0}"

if [ "$OPT2" = "--force-downgrade" ] \vert{}\vert{} [ "$MODE" = "--force-downgrade" ]; then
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
    rm -f "$META_FILE" "/tmp/openclash_${TAG}.ipk" "/tmp/openclash_${TAG}.apk"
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

get_installed_ver() {
    pkg_mgr="$1"
    if [ "$pkg_mgr" = "opkg" ]; then
        opkg list-installed 2>/dev/null | awk '/^luci-app-openclash / {print $3; exit}'
    else
        apk info -v luci-app-openclash 2>/dev/null | sed -n 's/^luci-app-openclash-//p' | head -n 1
    fi
}

# 版本号比较：返回 0 表示 v1 > v2，返回 1 表示 v1 <= v2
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

    a1="$(printf '%s' "$a1" \vert{} tr -cd '0-9')"; [ -z "$a1" ] && a1=0
    a2="$(printf '%s' "$a2" \vert{} tr -cd '0-9')"; [ -z "$a2" ] && a2=0
    a3="$(printf '%s' "$a3" \vert{} tr -cd '0-9')"; [ -z "$a3" ] && a3=0
    b1="$(printf '%s' "$b1" \vert{} tr -cd '0-9')"; [ -z "$b1" ] && b1=0
    b2="$(printf '%s' "$b2" \vert{} tr -cd '0-9')"; [ -z "$b2" ] && b2=0
    b3="$(printf '%s' "$b3" \vert{} tr -cd '0-9')"; [ -z "$b3" ] && b3=0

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

download_and_install() {
    pkg_mgr="$1"
    ext="$2"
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
    curl -sSL --retry 2 "$API_URL" -o "$META_FILE" \vert{}\vert{} die "获取 ${TAG} Release 信息失败"
    [ -s "$META_FILE" ] \vert{}\vert{} die "Release 信息为空: $META_FILE"

    download_url="$(jsonfilter -i "$META_FILE" -e '@.assets[*].browser_download_url' 2>/dev/null \vert{} grep "\.${ext}\$" | head -n 1)"
    if [ -z "$download_url" ]; then
        download_url="$(sed -n 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*'"\.${ext}"'\)".*/\1/p' "$META_FILE" | head -n 1)"
    fi
    [ -n "$download_url" ] || die "未在 ${TAG} 资源中找到 .${ext} 安装包"

    log "下载安装包: $download_url"
    curl -L --retry 2 "$download_url" -o "$pkg_path" || die "下载安装包失败"
    [ -s "$pkg_path" ] \vert{}\vert{} die "下载的安装包为空: $pkg_path"

    if [ "$pkg_mgr" = "opkg" ]; then
        if [ "$downgrade_flag" -eq 1 ]; then
            log "使用 opkg 强制降级安装 $pkg_path ..."
            opkg install --force-downgrade "$pkg_path" || die "opkg 降级安装失败"
        else
            log "使用 opkg 安装 $pkg_path ..."
            opkg install "$pkg_path" || die "opkg 安装失败"
        fi
    else
        log "使用 apk 安装 $pkg_path ..."
        apk add -q --force-overwrite --clean-protected --allow-untrusted "$pkg_path" || die "apk 安装失败"
    fi

    after_ver="$(get_installed_ver "$pkg_mgr")"
    log "安装后实际版本: ${after_ver:-未知}"
    if [ -n "$after_ver" ] && [ "$after_ver" != "$TARGET_VER" ]; then
        warn "实际版本仍为 ${after_ver}，未切换到 ${TARGET_VER}"
        return 1
    fi

    log "清理 LuCI 缓存..."
    rm -rf /tmp/luci-indexcache /tmp/luci-modulecache/*
    log "OpenClash ${TAG} 安装完成"
}

trap cleanup_tmp EXIT INT TERM

PKG_MGR="$(detect_pkg_mgr)"
FW_MODE="$(detect_fw_mode)"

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

install_deps "$PKG_MGR

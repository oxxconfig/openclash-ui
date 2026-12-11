#!/bin/sh
set -u

# OpenClash v0.47.096 一键安装脚本
# 用法：
#   sh install_oc_047096.sh                     # 自动检测包管理器与防火墙模式并安装
#   sh install_oc_047096.sh ipk-iptables        # 指定 iptables + ipk
#   sh install_oc_047096.sh apk-iptables        # 指定 iptables + apk
#   sh install_oc_047096.sh ipk-nftables        # 指定 nftables + ipk
#   sh install_oc_047096.sh apk-nftables        # 指定 nftables + apk

TAG="v0.47.096"
API_URL="https://api.github.com/repos/vernesong/OpenClash/releases/tags/${TAG}"
META_FILE="/tmp/openclash_${TAG}_release.json"
MODE="${1:-auto}"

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
    if command -v nft >/dev/null 2>&1 && ! command -v iptables >/dev/null 2>&1; then
        printf 'nftables\n'
    elif command -v iptables >/dev/null 2>&1; then
        printf 'iptables\n'
    elif command -v nft >/dev/null 2>&1; then
        printf 'nftables\n'
    else
        printf 'iptables\n'
    fi
}

install_deps() {
    pkg_mgr="$1"
    fw_mode="$2"

    if [ "$pkg_mgr" = "opkg" ]; then
        log "更新 opkg 软件源并安装依赖 (${fw_mode})..."
        opkg update || die "opkg update 失败"
        if [ "$fw_mode" = "nftables" ]; then
            opkg install bash dnsmasq-full curl ca-bundle ip-full ruby ruby-yaml kmod-tun kmod-inet-diag unzip kmod-nft-tproxy luci-compat luci luci-base || die "依赖安装失败"
        else
            opkg install bash iptables dnsmasq-full curl ca-bundle ipset ip-full iptables-mod-tproxy iptables-mod-extra ruby ruby-yaml kmod-tun kmod-inet-diag unzip luci-compat luci luci-base || die "依赖安装失败"
        fi
    else
        log "更新 apk 软件源并安装依赖 (${fw_mode})..."
        apk update || die "apk update 失败"
        if [ "$fw_mode" = "nftables" ]; then
            apk add bash dnsmasq-full curl ca-bundle ip-full ruby ruby-yaml kmod-tun kmod-inet-diag unzip kmod-nft-tproxy luci-compat luci luci-base || die "依赖安装失败"
        else
            apk add bash iptables dnsmasq-full curl ca-bundle ipset ip-full iptables-mod-tproxy iptables-mod-extra ruby ruby-yaml kmod-tun kmod-inet-diag unzip luci-compat luci luci-base || die "依赖安装失败"
        fi
    fi
}

download_and_install() {
    pkg_mgr="$1"
    ext="$2"
    pkg_path="/tmp/openclash_${TAG}.${ext}"

    log "获取 OpenClash ${TAG} Release 信息..."
    curl -L --retry 2 "$API_URL" -o "$META_FILE" || die "获取 ${TAG} Release 信息失败"
    [ -s "$META_FILE" ] || die "Release 信息为空: $META_FILE"

    download_url="$(jsonfilter -i "$META_FILE" -e '@.assets[*].browser_download_url' 2>/dev/null | grep "\.${ext}\$" | head -n 1)"
    if [ -z "$download_url" ]; then
        download_url="$(sed -n 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*'"\.${ext}"'\)".*/\1/p' "$META_FILE" | head -n 1)"
    fi
    [ -n "$download_url" ] || die "未在 ${TAG} 资源中找到 .${ext} 安装包"

    log "下载安装包: $download_url"
    curl -L --retry 2 "$download_url" -o "$pkg_path" || die "下载安装包失败"
    [ -s "$pkg_path" ] || die "下载的安装包为空: $pkg_path"

    if [ "$pkg_mgr" = "opkg" ]; then
        log "使用 opkg 安装 $pkg_path ..."
        opkg install "$pkg_path" || die "opkg 安装失败"
    else
        log "使用 apk 安装 $pkg_path ..."
        apk add -q --force-overwrite --clean-protected --allow-untrusted "$pkg_path" || die "apk 安装失败"
    fi

    log "清理 LuCI 缓存..."
    rm -rf /tmp/luci-indexcache /tmp/luci-modulecache/*
    log "OpenClash ${TAG} 安装完成"
}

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

install_deps "$PKG_MGR" "$FW_MODE"
download_and_install "$PKG_MGR" "$EXT"

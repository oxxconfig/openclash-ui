#!/bin/sh
set -u

# OpenClash 备用升级脚本（适用于 OpenWrt / ASH）
# 用法：
#   sh oc_update.sh           # 更新插件（并尝试更新核心/规则，视本地脚本而定）
#   sh oc_update.sh plugin    # 仅更新 OpenClash 插件
#   sh oc_update.sh core      # 更新内核（mihomo / clash）
#   sh oc_update.sh status    # 仅查看当前版本与可用更新脚本

ACTION="${1:-all}"
LOCK_FILE="/var/lock/oc_manual_update.lock"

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

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "缺少必要命令: $1"
}

cleanup() {
    rm -rf "$LOCK_FILE"
}

acquire_lock() {
    if [ -d "$LOCK_FILE" ]; then
        die "已有升级任务在运行（锁目录: $LOCK_FILE），请稍后再试"
    fi
    mkdir -p "$LOCK_FILE" || die "无法创建锁目录: $LOCK_FILE"
    trap cleanup EXIT INT TERM
}

show_status() {
    log "检查当前 OpenClash 环境与可用脚本..."

    if command -v uci >/dev/null 2>&1; then
        branch="$(uci -q get openclash.config.release_branch || echo '未知')"
        core_type="$(uci -q get openclash.config.core_type || echo '未知')"
        printf '  - release_branch: %s\n' "$branch"
        printf '  - core_type:      %s\n' "$core_type"
    fi

    if command -v opkg >/dev/null 2>&1; then
        pkg_ver="$(opkg list-installed 2>/dev/null | awk '/^luci-app-openclash / {print $3}')"
        [ -n "$pkg_ver" ] && printf '  - opkg 插件版本: %s\n' "$pkg_ver"
    fi

    for s in \
        /usr/share/openclash/openclash_update.sh \
        /usr/share/openclash/openclash_core.sh \
        /usr/share/openclash/openclash_geoip.sh \
        /usr/share/openclash/openclash_geosite.sh \
        /usr/share/openclash/openclash_chnroute.sh
    do
        if [ -x "$s" ] || [ -f "$s" ]; then
            printf '  - 发现脚本: %s\n' "$s"
        fi
    done
}

run_script_if_exists() {
    script_path="$1"
    shift
    if [ -f "$script_path" ]; then
        log "执行: sh $script_path $*"
        sh "$script_path" "$@"
        rc=$?
        if [ "$rc" -ne 0 ]; then
            warn "$script_path 退出码为 $rc"
            return "$rc"
        fi
        return 0
    else
        warn "未找到脚本: $script_path，跳过"
        return 1
    fi
}

refresh_luci_cache() {
    log "清理 LuCI 缓存..."
    rm -rf /tmp/luci-indexcache /tmp/luci-modulecache/*
}

update_plugin() {
    if [ -f /usr/share/openclash/openclash_update.sh ]; then
        run_script_if_exists /usr/share/openclash/openclash_update.sh
    elif command -v opkg >/dev/null 2>&1; then
        log "未找到 openclash_update.sh，尝试使用 opkg 更新 luci-app-openclash..."
        opkg update && opkg upgrade luci-app-openclash || warn "opkg 更新未成功，请检查软件源或手动下载 ipk/apk"
    else
        warn "当前系统未找到插件更新脚本或 opkg"
    fi
}

update_core() {
    if [ -f /usr/share/openclash/openclash_core.sh ]; then
        core_type="Meta"
        command -v uci >/dev/null 2>&1 && core_type="$(uci -q get openclash.config.core_type || echo 'Meta')"
        run_script_if_exists /usr/share/openclash/openclash_core.sh "$core_type" || run_script_if_exists /usr/share/openclash/openclash_core.sh
    else
        warn "未找到 /usr/share/openclash/openclash_core.sh"
    fi
}

require_cmd date
require_cmd mkdir
require_cmd rm

case "$ACTION" in
    status)
        show_status
        ;;
    plugin)
        acquire_lock
        show_status
        update_plugin
        refresh_luci_cache
        log "插件更新流程结束"
        ;;
    core)
        acquire_lock
        show_status
        update_core
        refresh_luci_cache
        log "核心更新流程结束"
        ;;
    all)
        acquire_lock
        show_status
        update_plugin
        update_core
        refresh_luci_cache
        log "全部检查/更新步骤执行完毕"
        ;;
    *)
        die "不支持的参数: $ACTION（可用参数: all | plugin | core | status）"
        ;;
esac

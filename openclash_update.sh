#!/bin/sh
set -u

# OpenClash 备用升级脚本（适用于 OpenWrt / ASH）
# 交互菜单用法：
#   sh openclash_update.sh
# 命令行用法：
#   sh openclash_update.sh plugin | core | all | status

LOCK_FILE="/var/lock/oc_manual_update.lock"
LOCK_HELD=0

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
    if [ "$LOCK_HELD" -eq 1 ]; then
        rm -rf "$LOCK_FILE"
        LOCK_HELD=0
    fi
}

acquire_lock() {
    if [ "$LOCK_HELD" -eq 1 ]; then
        return 0
    fi
    if [ -d "$LOCK_FILE" ]; then
        die "已有升级任务在运行（锁目录: $LOCK_FILE），请稍后再试"
    fi
    mkdir -p "$LOCK_FILE" || die "无法创建锁目录: $LOCK_FILE"
    LOCK_HELD=1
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

run_action() {
    case "$1" in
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
            die "不支持的参数: $1（可用参数: all | plugin | core | status）"
            ;;
    esac
}

show_menu() {
    printf '\n========================================\n'
    printf '      OpenClash 备用升级菜单\n'
    printf '========================================\n'
    printf '  1) 执行插件升级（推荐先单跑 plugin）\n'
    printf '  2) 按需升级内核（Meta）\n'
    printf '  3) 一键执行全部升级项\n'
    printf '  4) 查看当前环境与脚本状态\n'
    printf '  0) 退出\n'
    printf '========================================\n'
}

interactive_menu() {
    if [ ! -t 0 ]; then
        die "当前非交互终端，请传入参数: plugin | core | all | status"
    fi

    show_status
    while true; do
        show_menu
        printf '请输入数字选择 [0-4]: '
        IFS= read -r choice || exit 0
        case "$choice" in
            1)
                run_action plugin
                ;;
            2)
                run_action core
                ;;
            3)
                run_action all
                ;;
            4)
                run_action status
                ;;
            0)
                log "已退出"
                exit 0
                ;;
            *)
                warn "无效输入: $choice，请输入 0 到 4 之间的数字"
                ;;
        esac
    done
}

require_cmd date
require_cmd mkdir
require_cmd rm

if [ "$#" -eq 0 ]; then
    interactive_menu
else
    run_action "$1"
fi

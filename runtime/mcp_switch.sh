#!/system/bin/sh
# LemonCore MCP 一键开关 v3（迁移后：8788 由 LemonCore 提供）
C=/data/adb/lemon_core
export PATH=/data/adb/magisk:/system/bin:$PATH
case "$1" in
    off)    touch $C/.paused; sh $C/lemoncore.sh stop ;;
    on)     rm -f $C/.paused; sh $C/lemoncore.sh start ;;
    status) sh $C/lemoncore.sh status ;;
    *) echo "用法: mcp_switch.sh on|off|status" ;;
esac

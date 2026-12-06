# defender_rules.awk v1.1 · 柠檬防御者特征引擎（支持批量单趟扫描，20261001）
#   mode=single : 单文件 → 输出 "分数|等级|规则"
#   mode=batch  : 多文件 → 仅输出命中行 "路径|分数|等级|规则"
BEGIN { s=0; h=""; cur="" }
function flush(   lv){
  if (cur == "") return
  lv = "OK"
  if (s >= 90) lv = "P0-CRIT"
  else if (s >= 60) lv = "P1-HIGH"
  else if (s >= 30) lv = "P2-MED"
  if (mode == "single") printf "%d|%s|%s", s, lv, h
  else if (lv != "OK") printf "%s|%d|%s|%s\n", cur, s, lv, h
  cur = ""; s = 0; h = ""; for (k in d) delete d[k]
}
FNR == 1 { flush(); cur = FILENAME; if (mode == "single") cur = "S" }
/of=[[:space:]]*\/dev\/(block|mmcblk|sd[a-z]|ufs|by-name)/          { if(!d0){d0=1;s+=100;h=h" BLK_DD"} }
/(^|[^a-z])(mke2fs|mkfs[. ]|mkdosfs|mkntfs)/                        { if(!d1){d1=1;s+=100;h=h" MKFS"} }
/>[[:space:]]*\/dev\/block\//                                       { if(!d2){d2=1;s+=100;h=h" BLK_REDIR"} }
/\/dev\/block\/(by-name\/)?(sda|mmcblk|ufs|sde|sdf)[0-9]*/          { if(!d3){d3=1;s+=90;h=h" BLK_DEV"} }
/rm[[:space:]]+-[a-zA-Z]*r[a-zA-Z]*f?[[:space:]]+\/([[:space:]]|$|\*)/ { if(!d4){d4=1;s+=100;h=h" RM_ROOT"} }
/(sgdisk|parted|fdisk)[[:space:]].*(rm|delete|wipe|mklabel)/        { if(!d5){d5=1;s+=100;h=h" PART_WIPE"} }
/(fastboot|reboot)[[:space:]]+(erase|format|wipe)/                  { if(!d6){d6=1;s+=100;h=h" FASTBOOT_ERASE"} }
/\/proc\/sysrq-trigger/                                             { if(!d7){d7=1;s+=80;h=h" SYSREQ"} }
/(wipe|format)[[:space:]]+(\/data|\/system|\/cache|\/boot|\/metadata|userdata)/ { if(!d8){d8=1;s+=100;h=h" WIPE_PART"} }
/(base64[[:space:]]+-d|base64[[:space:]]+--decode).*\|[[:space:]]*(sh|bash|ash|mksh)/ { if(!d9){d9=1;s+=70;h=h" B64_PIPE"} }
/(curl|wget|busybox[[:space:]]+wget).*\|[[:space:]]*(sh|bash|ash|mksh)/ { if(!d10){d10=1;s+=70;h=h" DL_PIPE"} }
/eval[[:space:]]+\$/                                                { if(!d11){d11=1;s+=45;h=h" EVAL"} }
/\/dev\/tcp\//                                                      { if(!d12){d12=1;s+=70;h=h" DEV_TCP"} }
/(nc|ncat|netcat)[[:space:]]+-[a-zA-Z]*[ec]/                        { if(!d13){d13=1;s+=65;h=h" NC_EXEC"} }
/(curl|wget).*\.(sh|dex|so|apk)/                                    { if(!d14){d14=1;s+=50;h=h" DL_PAYLOAD"} }
/chmod[[:space:]]+[0-7]*7[0-7]*[[:space:]]+(\/tmp|\/data\/local\/tmp)/ { if(!d15){d15=1;s+=40;h=h" CHMOD_TMP"} }
/(su[[:space:]]+-c|sudo).*((rm[[:space:]]+-rf[[:space:]]+\/)|dd[[:space:]]|mke2fs|mkfs)/ { if(!d16){d16=1;s+=90;h=h" SU_DESTRUCTIVE"} }
/insmod[[:space:]]+.*\.ko/                                          { if(!d17){d17=1;s+=50;h=h" INSMOD"} }
/pm[[:space:]]+(uninstall|disable-user).*--user[[:space:]]+0/       { if(!d18){d18=1;s+=35;h=h" PM_UNINSTALL"} }
/[A-Za-z0-9+\/]{300,}={0,2}/                                        { if(!d19){d19=1;s+=35;h=h" BIG_B64"} }
/resetprop/                                                         { if(!d20){d20=1;s+=12;h=h" RESETPROP"} }
/(setsid|nohup)/                                                    { if(!d21){d21=1;s+=15;h=h" DETACH"} }
/(curl|wget)[[:space:]]+https?:\/\//                                { if(!d22){d22=1;s+=25;h=h" NET_DL"} }
END { flush() }

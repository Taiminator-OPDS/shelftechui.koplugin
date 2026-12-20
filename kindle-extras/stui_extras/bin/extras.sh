#!/bin/sh
# ShelfTechUI Kindle extras (beta). Run from KUAL, as root, on a jailbroken
# Kindle with KOReader. Every change has its undo in the same menu, and every
# picture of Amazon's is backed up (in backup/) before it's replaced.
#
#   boot_on / boot_off        start KOReader once the Kindle has booted, in
#                             place of Amazon's home screen (quitting KOReader
#                             brings Amazon's back). Skip it once: a file
#                             named KOREADER_NO_BOOT at the top of the drive.
#   screen_free / screen_amazon   the terminal boot screen, a skull drawn line
#                             by line as the Kindle starts, in place of
#                             Amazon's boot pictures and progress bar
#   usb_free / usb_amazon     the terminal USB drive picture
#   off_graffiti / off_amazon graffiti on the power-off picture
#   ota_block / ota_allow     keep Amazon's firmware updates away (an update
#                             can undo the jailbreak), or let them in again
#   state                     every setting, as key=value
#
# The pictures are made on this Kindle at its own size (bin/render.lua, run
# with KOReader's own tools) from the art in art/.

EXT=/mnt/us/extensions/stui_extras
ART=$EXT/art
SCR=$EXT/screens
BAK=$EXT/backup
LOG=$EXT/log.txt
KO=/mnt/us/koreader
JOB=/etc/upstart/stx_koreader.conf
LINEJOB=/etc/upstart/stx_bootline.conf
STX=/usr/share/blanket/stx
# Amazon's boot pictures, where this firmware has them
BOOTPICS="/usr/share/blanket/splash/bg_logo.png /opt/amazon/low_level_screens/splash.png /opt/amazon/low_level_screens/reboot.png /opt/amazon/low_level_screens/splash_bar.png"
OFFPIC=/usr/share/blanket/shutdown/bg_reboot.png

say() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"
    echo "$*"
    # (from KUAL: on the screen too)
    [ -n "$KUAL_FROM_KOREADER" ] && return
    eips 0 1 "                                                  " > /dev/null 2>&1
    eips 0 1 "$*" > /dev/null 2>&1
}

rw() { mntroot rw > /dev/null 2>&1 || mount -o remount,rw / ; }
ro() { sync; mntroot ro > /dev/null 2>&1 || mount -o remount,ro / ; }

# a system file's backup (made once, before it's first replaced)
bakname() { echo "$1" | sed 's|^/||; s|/|__|g'; }
backup() { mkdir -p "$BAK"; [ -f "$BAK/$(bakname "$1")" ] || cp "$1" "$BAK/$(bakname "$1")"; }
restore() { b="$BAK/$(bakname "$1")"; [ -f "$b" ] && cp "$b" "$1" && echo "restored $1" >> "$LOG"; }

# a picture made for this Kindle: render JOB ARGS... (KOReader's LuaJIT)
render() {
    [ -x "$KO/luajit" ] || { say "KOReader not found in /mnt/us/koreader"; return 1; }
    ( cd "$KO" && ./luajit "$EXT/bin/render.lua" "$@" ) > /dev/null 2>> "$LOG"
}

# a PNG's width and height (from its header)
pngsize() {
    set -- $(od -An -tu1 -j16 -N8 "$1" 2> /dev/null)
    echo "$(( ($1 << 24) + ($2 << 16) + ($3 << 8) + $4 )) $(( ($5 << 24) + ($6 << 16) + ($7 << 8) + $8 ))"
}

# where the updater may be (it moves between firmwares)
OTA_DIRS="/usr/bin /usr/sbin /bin /sbin /usr/local/bin /opt/amazon/bin /opt/amazon/ebook/bin"
ota_state() {
    for d in $OTA_DIRS; do
        for b in otaupd otav3; do [ -e "$d/$b" ] && { echo allowed; return; }; done
    done
    for d in $OTA_DIRS; do
        for b in otaupd otav3; do [ -e "$d/$b~" ] && { echo blocked; return; }; done
    done
    echo "not found"
}

state() {
    echo "boot=$([ -f "$JOB" ] && echo on || echo off)"
    echo "ota=$(ota_state)"
    echo "screen=$([ -f "$LINEJOB" ] && echo free || echo amazon)"
    v=amazon
    for f in /usr/share/blanket/usb/*.png; do [ -f "$SCR/usb/$(basename "$f")" ] && cmp -s "$f" "$SCR/usb/$(basename "$f")" && { v=free; break; }; done
    echo "usb=$v"
    v=amazon; [ -f "$SCR/off.png" ] && cmp -s "$OFFPIC" "$SCR/off.png" && v=graffiti
    echo "off=$v"
}

write_job() {
    cat > "$JOB" <<'JOBEOF'
# ShelfTechUI Kindle extras: KOReader in place of the Kindle's home screen,
# once it has booted. Off: KUAL -> ShelfTechUI extras -> Start KOReader at
# boot: Off. Skip it once: a file named KOREADER_NO_BOOT at the top of the
# USB drive.
start on framework_ready and started kb and started pillow
task
script
    # (once per boot: quitting KOReader, or a crash, brings back Amazon's
    # interface, which must not start KOReader again)
    [ -e /tmp/stx_koreader_started ] && exit 0
    touch /tmp/stx_koreader_started
    [ -e /mnt/us/KOREADER_NO_BOOT ] && exit 0
    [ -x /mnt/us/koreader/koreader.sh ] || exit 0
    touch /tmp/stx_bootline_done
    [ -f /usr/share/blanket/stx/final.png ] && eips -f -g /usr/share/blanket/stx/final.png > /dev/null 2>&1
    sleep 3
    cd /mnt/us/koreader
    ( /mnt/us/koreader/koreader.sh --framework_stop > /dev/null 2>&1 & )
end script
JOBEOF
    chmod 644 "$JOB"
}

# The boot screen, drawn as the Kindle boots. Progress is the share of system
# jobs started, against how many were running when the last boot finished
# (/var/local/stx_bootjobs). The skull and terminal (anim/, listed in
# anim.txt: file x y waveform) are drawn strip by strip in step with it, done
# by 90%; the loading lines under them are spread over the boot. Places come
# from geom (made for this screen by render.lua).
write_linejob() {
    ev="startup"; grep -q display_ready /etc/upstart/battery.conf 2> /dev/null && ev="display_ready"
    . "$STX/geom"
    cat > "$LINEJOB" <<JOBEOF
# ShelfTechUI Kindle extras: the boot screen. Undo: KUAL -> ShelfTechUI
# extras -> Boot screen: Amazon.
start on $ev
stop on framework_ready
script
    A=$STX/anim
    T=\$(cat /var/local/stx_bootjobs 2> /dev/null || true); [ -n "\$T" ] || T=60
    N=\$(wc -l < \$A/anim.txt)
    NL=\$(ls $STX/line*.png | wc -l); NL=\$((NL - 1))
    eips -f -g $STX/blank.png > /dev/null 2>&1 || true
    last=-1; i=0; t=0; sp=0; fixes=0
    # Something later in the boot can wipe the screen: a pixel of the first
    # strip, black from then on, is read each turn; gone white, everything
    # drawn so far is drawn again, three times a boot at most
    FBL=\$(cat /sys/class/graphics/fb0/stride 2> /dev/null || echo 0)
    BPP=\$(cat /sys/class/graphics/fb0/bits_per_pixel 2> /dev/null || echo 8)
    px() { [ "\$FBL" -gt 0 ] || return; dd if=/dev/fb0 bs=1 skip=\$((\$2 * FBL + \$1 * BPP / 8)) count=1 2> /dev/null | od -An -tu1 | tr -d ' '; }
    draw() {
        set -- \$(sed -n "\${1}p" \$A/anim.txt)
        eips -g \$A/\$1 -x \$2 -y \$3 -w \$4 > /dev/null 2>&1 || eips -g \$A/\$1 -x \$2 -y \$3 > /dev/null 2>&1 || true
    }
    line() { eips -g $STX/\$(printf 'line%02d.png' \$1) -x $LINE_X -y $LINE_Y > /dev/null 2>&1 || true; }
    redraw() {
        j=1
        for m in \$(grep -n -E '^(skull_all|upto_prompt)' \$A/anim.txt | cut -d: -f1); do [ \$m -le \$i ] && j=\$m; done
        while [ \$j -le \$i ]; do draw \$j; j=\$((j + 1)); done
        [ \$last -ge 0 ] && line \$last
    }
    while [ ! -e /tmp/stx_bootline_done ] && [ \$t -lt 300 ]; do
        n=\$(initctl list 2> /dev/null | grep -c 'start/' || true)
        k=\$((n * NL / T)); [ \$k -ge \$NL ] && k=\$((NL - 1))
        want=\$((n * N * 10 / (T * 9))); [ \$want -gt \$N ] && want=\$N
        busy=0
        # Amazon's splash module repaints the whole screen once when it
        # starts: everything again over it
        if [ \$sp = 0 ] && initctl status splash 2> /dev/null | grep -q 'start/'; then
            sp=1; sleep 1; i=0; last=-1
        fi
        if [ \$i -ge 2 ] && [ \$fixes -lt 3 ]; then
            v=\$(px $PROBE_X $PROBE_Y)
            if [ -n "\$v" ] && [ "\$v" -gt 128 ]; then fixes=\$((fixes + 1)); redraw; fi
        fi
        if [ \$i -lt \$want ]; then i=\$((i + 1)); busy=1; draw \$i; fi
        if [ \$k -gt \$last ]; then last=\$((last + 1)); busy=1; line \$last; fi
        [ \$busy = 1 ] || { sleep 1; t=\$((t + 1)); }
    done
end script
pre-stop script
    (initctl list 2> /dev/null | grep -c 'start/' > /var/local/stx_bootjobs) || true
    rm -f /var/local/stx_kpp_try
    eips -f -g $STX/final.png > /dev/null 2>&1 || true
end script
JOBEOF
    chmod 644 "$LINEJOB"
}

# Amazon's interface job (lab126_gui.conf), rebuilt from its backup with one
# line changed: it asks kpp.sh whether to skip the KPP progress bar, so the
# terminal boot screen stays up. Left alone if it isn't as expected.
patch_gui() {
    G=/etc/upstart/lab126_gui.conf
    backup "$G"; O="$BAK/$(bakname "$G")"
    grep -q stx/kpp.sh "$G" && return 0
    awk '
        /^ *lipc-set-prop com.lab126.bootactions load progressbar \|\| \\$/ && !b { sub(/lipc-set-prop/, "{ [ -x /usr/share/blanket/stx/kpp.sh ] \\&\\& /usr/share/blanket/stx/kpp.sh; } || lipc-set-prop"); b=1 }
        { print }' "$O" > /tmp/stx_gui.conf
    if [ "$(grep -c stx/kpp.sh /tmp/stx_gui.conf)" = 1 ] && [ "$(wc -l < /tmp/stx_gui.conf)" = "$(wc -l < "$O")" ]; then
        cp /tmp/stx_gui.conf "$G" && echo "patched $G" >> "$LOG"
    else
        echo "lab126_gui.conf not as expected: progress bar left alone" >> "$LOG"
    fi
}

# The pictures for this Kindle, made once (again after an update of the art)
make_boot() {
    [ -f "$SCR/boot/geom" ] && [ "$SCR/boot/geom" -nt "$ART/anim/anim.txt" ] && return 0
    ref=""; for f in $BOOTPICS; do [ -f "$f" ] && { set -- $(pngsize "$f"); [ "$1" -ge 600 ] && { ref=$f; break; }; }; done
    [ -n "$ref" ] || { say "No full-screen boot picture found: nothing changed"; return 1; }
    rm -rf "$SCR/boot"; mkdir -p "$SCR/boot/anim"
    say "Making the boot screen for this Kindle…"
    render anim "$ART" "$ref" "$SCR/boot" || { say "Couldn't make the boot screen: see log.txt"; return 1; }
    for p in final blank; do
        src=$ART/$p.png; [ $p = blank ] && src=$ART/anim/blank.png
        render fit "$src" "$ref" "$SCR/boot/$p.png" || return 1
    done
}

case "$1" in
boot_on)
    [ -x "$KO/koreader.sh" ] || { say "KOReader not found in /mnt/us/koreader"; exit 1; }
    rw; write_job; ro
    say "KOReader starts at boot: restart to see it"
    ;;
boot_off)
    rw; rm -f "$JOB"; ro
    say "Amazon's home screen at boot"
    ;;
screen_free)
    make_boot || exit 1
    rw
    for f in $BOOTPICS; do
        [ -f "$f" ] || continue
        backup "$f"
        render fit "$ART/$(basename "$f")" "$BAK/$(bakname "$f")" "$f" && echo "screen $f" >> "$LOG"
    done
    mkdir -p "$STX/anim"
    cp "$SCR"/boot/line*.png "$SCR/boot/final.png" "$SCR/boot/blank.png" "$SCR/boot/geom" "$STX/"
    cp "$SCR"/boot/anim/* "$STX/anim/"
    cp "$EXT/bin/kpp.sh" "$STX/kpp.sh" && chmod 755 "$STX/kpp.sh"
    patch_gui
    rm -f /var/local/stx_kpp_try /var/local/stx_kpp_off
    write_linejob
    ro
    say "Terminal boot screen on: restart to see it"
    ;;
screen_amazon)
    rw
    for f in $BOOTPICS; do [ -f "$f" ] && restore "$f"; done
    restore /etc/upstart/lab126_gui.conf
    rm -f "$LINEJOB" /var/local/stx_kpp_try /var/local/stx_kpp_off; rm -rf "$STX"
    ro
    say "Amazon's boot screen is back"
    ;;
usb_free)
    # every full-screen picture in Amazon's USB folder (others are left)
    mkdir -p "$SCR/usb"; n=0
    rw
    for f in /usr/share/blanket/usb/*.png; do
        [ -f "$f" ] || continue
        set -- $(pngsize "$f")
        [ "$1" -ge 600 ] && [ "$2" -ge 800 ] || continue
        backup "$f"
        render fit "$ART/usb.png" "$BAK/$(bakname "$f")" "$SCR/usb/$(basename "$f")" \
            && cp "$SCR/usb/$(basename "$f")" "$f" && n=$((n + 1))
    done
    ro
    if [ $n -gt 0 ]; then say "Terminal USB screen on: plug in to see it"; else say "No USB picture found: nothing changed"; fi
    ;;
usb_amazon)
    rw
    for f in /usr/share/blanket/usb/*.png; do restore "$f"; done
    ro
    say "Amazon's USB screen is back"
    ;;
off_graffiti)
    [ -f "$OFFPIC" ] || { say "No power-off picture found: nothing changed"; exit 1; }
    backup "$OFFPIC"
    mkdir -p "$SCR"
    say "Painting the power-off screen…"
    render over "$ART/off_graffiti_layer.png" "$BAK/$(bakname "$OFFPIC")" "$SCR/off.png" \
        || { say "Couldn't make the picture: see log.txt"; exit 1; }
    rw; cp "$SCR/off.png" "$OFFPIC"; ro
    say "Graffiti power-off screen on"
    ;;
off_amazon)
    rw; restore "$OFFPIC"; ro
    say "Amazon's power-off screen is back"
    ;;
ota_block)
    rw; n=0
    for d in $OTA_DIRS; do
        for b in otaupd otav3; do [ -e "$d/$b" ] && mv "$d/$b" "$d/$b~" && n=$((n + 1)); done
    done
    rm -f /mnt/us/update*.bin
    ro
    if [ $n -gt 0 ]; then say "Amazon's updates blocked"; else say "Updater not found: nothing changed"; fi
    ;;
ota_allow)
    rw
    for d in $OTA_DIRS; do
        for b in otaupd otav3; do [ -e "$d/$b~" ] && mv "$d/$b~" "$d/$b"; done
    done
    ro
    say "Amazon's updates allowed"
    ;;
state)
    state
    ;;
*)
    echo "usage: extras.sh boot_on|boot_off|screen_free|screen_amazon|usb_free|usb_amazon|off_graffiti|off_amazon|ota_block|ota_allow|state"
    exit 1
    ;;
esac

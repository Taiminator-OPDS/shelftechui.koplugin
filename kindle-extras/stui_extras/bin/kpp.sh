#!/bin/sh
# ShelfTechUI Kindle extras: asked by Amazon's lab126_gui job (patched by extras.sh
# screen_free) whether to skip the KPP progress bar so the terminal boot
# screen stays up. Exit 0 = skip it, 1 = show it as usual.
# Fail-safe: a boot that skipped it and never reached framework_ready (the
# boot screen job clears stx_kpp_try there) turns skipping off for good.
[ -e /etc/upstart/stx_bootline.conf ] || exit 1
# only while the boot screen is drawing: Amazon's interface also starts
# outside a boot (after KOReader, after USB), and those starts must not trip
# the fail-safe below
initctl status stx_bootline 2> /dev/null | grep -q 'start/' || exit 1
[ -e /var/local/stx_kpp_off ] && exit 1
if [ -e /var/local/stx_kpp_try ]; then touch /var/local/stx_kpp_off; exit 1; fi
touch /var/local/stx_kpp_try
# (as when the bar fails to start)
rm -f /var/local/decanter/KPP_SPLASH_STARTED
exit 0

# ShelfTechUI Kindle extras (beta)

Optional changes to the Kindle itself, to go with ShelfTechUI: KOReader at boot, a terminal boot screen with a skull drawn line by line, a terminal USB picture, and graffiti on the power-off screen.

**For jailbroken Kindles only**, with [KUAL](https://www.mobileread.com/forums/showthread.php?t=203326) and KOReader installed in `/mnt/us/koreader`. Nothing here is installed by the ShelfTechUI plugin or its updates: you add it yourself, and you choose each part.

This is a beta. It changes files on the Kindle's system partition. Every change has an undo in the same menu, and every one of Amazon's pictures is backed up before it is replaced. It has been run on a Kindle Paperwhite 5. Other models should work, but haven't been tried yet.

## Install

1. Unzip `shelftechui-kindle-extras.zip` and copy the `stui_extras` folder into the `extensions` folder at the top of the Kindle's USB drive.
2. Eject, then open KUAL. You'll see **ShelfTechUI extras (beta)**.

## What's in the menu

| Setting | What it does | Undo |
|---|---|---|
| Start KOReader at boot | KOReader opens once the Kindle has started, in place of Amazon's home screen. Quitting KOReader brings Amazon's back. To skip it once, put a file named `KOREADER_NO_BOOT` at the top of the USB drive. | Start KOReader at boot: Off |
| Boot screen: terminal | A terminal and a skull, drawn line by line as the Kindle starts, in place of Amazon's boot pictures and progress bar. If a boot ever stalls with it on, the next boot brings Amazon's progress bar back by itself. | Boot screen: Amazon's |
| USB screen: terminal | A terminal picture when the Kindle is a USB drive. | USB screen: Amazon's |
| Power-off screen: graffiti | Graffiti sprayed over your Kindle's own power-off picture. | Power-off screen: Amazon's |
| Block Amazon updates | Stops Amazon's firmware updates, which can undo a jailbreak. You also miss Amazon's fixes until you allow them again. | Allow Amazon updates |

The pictures are made on your Kindle, at its own screen size, the first time you turn each one on. That takes a few seconds.

## Removing it

Set everything back to Amazon's (and Start KOReader at boot: Off), then delete the `stui_extras` folder.

## Files it changes

- `/etc/upstart/stx_koreader.conf`, `/etc/upstart/stx_bootline.conf` (added; removed by the undo)
- `/etc/upstart/lab126_gui.conf`: one line, so the boot screen can skip Amazon's progress bar (restored from the backup by the undo)
- Amazon's boot, USB and power-off pictures in `/usr/share/blanket` and `/opt/amazon/low_level_screens` (backed up in `stui_extras/backup`)
- `/usr/share/blanket/stx/` (the boot screen's pictures; removed by the undo)
- The updater, renamed `otaupd~` / `otav3~` while updates are blocked

A log of everything it does is kept in `stui_extras/log.txt`.

## Art

The art is ShelfTechUI's own. Only the graffiti layer ships: it is painted onto your Kindle's own picture there. `tools/graffiti_layer.py` remakes it.

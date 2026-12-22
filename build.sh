#!/usr/bin/env bash
# Builds dist/lily-of-r-rufus_VERSION_all.deb and dist/lily-of-r-rufus-VERSION.tar.gz
# Usage: packaging/build.sh 1.0.0
set -euo pipefail
VERSION="${1:-1.0.0}"
cd "$(dirname "$0")/.."
FINAL="$PWD/dist"; rm -rf "$FINAL"; mkdir -p "$FINAL"
DIST="$(mktemp -d)"   # build where file permissions are kept

stage() {  # $1 = staging root, $2 = prefix (/usr or /usr/local)
  local R="$1" P="$2"
  install -d "$R$P/lib/lily-of-r-rufus" "$R$P/bin" "$R$P/share/applications" \
    "$R$P/share/icons/hicolor/scalable/apps" "$R/usr/share/polkit-1/actions"
  install -m 644 lily_of_r_rufus.R "$R$P/lib/lily-of-r-rufus/lily_of_r_rufus.R"

  # Runs as root (through pkexec): passes the display along so the window can open
  cat > "$R$P/lib/lily-of-r-rufus/lily-root" <<EOT
#!/bin/sh
export DISPLAY="\$1"
[ -n "\$2" ] && export XAUTHORITY="\$2"
exec Rscript $P/lib/lily-of-r-rufus/lily_of_r_rufus.R
EOT
  chmod 755 "$R$P/lib/lily-of-r-rufus/lily-root"

  # The command users run: asks for the admin password, then starts the app
  cat > "$R$P/bin/lily-of-r-rufus" <<EOT
#!/bin/sh
exec pkexec $P/lib/lily-of-r-rufus/lily-root "\${DISPLAY:-:0}" "\${XAUTHORITY:-\$HOME/.Xauthority}"
EOT
  chmod 755 "$R$P/bin/lily-of-r-rufus"

  cat > "$R$P/share/applications/lily-of-r-rufus.desktop" <<EOT
[Desktop Entry]
Type=Application
Name=Lily_of_R_Rufus
Comment=Create bootable USB drives
Exec=$P/bin/lily-of-r-rufus
Icon=lily-of-r-rufus
Terminal=false
Categories=System;Utility;
Keywords=usb;iso;bootable;format;
EOT

  install -m 644 packaging/lily-of-r-rufus.svg "$R$P/share/icons/hicolor/scalable/apps/lily-of-r-rufus.svg"

  cat > "$R/usr/share/polkit-1/actions/io.github.lily-of-r-rufus.policy" <<EOT
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN" "http://www.freedesktop.org/standards/PolicyKit/1.0/policyconfig.dtd">
<policyconfig>
  <action id="io.github.lily-of-r-rufus.run">
    <description>Run Lily_of_R_Rufus</description>
    <message>Lily_of_R_Rufus needs administrator access to write to USB drives</message>
    <defaults>
      <allow_any>auth_admin</allow_any>
      <allow_inactive>auth_admin</allow_inactive>
      <allow_active>auth_admin</allow_active>
    </defaults>
    <annotate key="org.freedesktop.policykit.exec.path">$P/lib/lily-of-r-rufus/lily-root</annotate>
    <annotate key="org.freedesktop.policykit.exec.allow_gui">true</annotate>
  </action>
</policyconfig>
EOT
}

# ---- .deb ----
DEB="$DIST/deb"; stage "$DEB" /usr
install -d "$DEB/DEBIAN"
cat > "$DEB/DEBIAN/control" <<EOT
Package: lily-of-r-rufus
Version: $VERSION
Section: utils
Priority: optional
Architecture: all
Depends: r-base-core, tk, pkexec | policykit-1, util-linux, parted, dosfstools, exfatprogs, ntfs-3g, e2fsprogs, rsync, udev, coreutils
Recommends: wimtools
Maintainer: Lily_of_R_Rufus Maintainers <noreply@example.com>
Description: USB writer and formatter inspired by Rufus, written in R
 Writes ISO/IMG images to USB drives, creates UEFI Windows installer
 drives and formats drives as FAT32, exFAT, NTFS or ext4.
EOT
dpkg-deb --build --root-owner-group "$DEB" "$DIST/lily-of-r-rufus_${VERSION}_all.deb" >/dev/null

# ---- Generic tarball (Fedora, Arch, openSUSE, ...) ----
T="$DIST/lily-of-r-rufus-$VERSION"; stage "$T/root" /usr/local
cat > "$T/install.sh" <<'EOT'
#!/bin/sh
set -e
[ "$(id -u)" = 0 ] || { echo "Run with sudo"; exit 1; }
cd "$(dirname "$0")"
cp -r --no-preserve=ownership root/. /
chmod 755 /usr/local/bin/lily-of-r-rufus /usr/local/lib/lily-of-r-rufus/lily-root
echo "Installed. Required: R, tk, parted, dosfstools, exfatprogs, ntfs-3g, e2fsprogs, rsync, polkit, wimlib (optional)."
echo "Run: lily-of-r-rufus"
EOT
cat > "$T/uninstall.sh" <<'EOT'
#!/bin/sh
[ "$(id -u)" = 0 ] || { echo "Run with sudo"; exit 1; }
rm -rf /usr/local/lib/lily-of-r-rufus /usr/local/bin/lily-of-r-rufus /usr/local/share/applications/lily-of-r-rufus.desktop \
  /usr/local/share/icons/hicolor/scalable/apps/lily-of-r-rufus.svg /usr/share/polkit-1/actions/io.github.lily-of-r-rufus.policy
EOT
chmod 755 "$T/install.sh" "$T/uninstall.sh"
tar -C "$DIST" --owner=0 --group=0 -czf "$DIST/lily-of-r-rufus-$VERSION.tar.gz" "lily-of-r-rufus-$VERSION"
cp "$DIST"/lily-of-r-rufus_${VERSION}_all.deb "$DIST"/lily-of-r-rufus-$VERSION.tar.gz "$FINAL"/
rm -rf "$DIST"
ls -1 "$FINAL"

# Lily_of_R_Rufus

A Linux USB writer written in R, inspired by [Rufus](https://github.com/pbatard/rufus). GPL-3.0.
Writes ISO/IMG files, creates UEFI Windows installer drives, formats FAT32/exFAT/NTFS/ext4.

## Install

**Ubuntu / Debian / Mint** (download the `.deb` from Releases):
```
sudo apt install ./lily-of-r-rufus_1.0.0_all.deb
```

**Other distros** (download the `.tar.gz` from Releases):
```
tar xf lily-of-r-rufus-1.0.0.tar.gz && cd lily-of-r-rufus-1.0.0 && sudo sh install.sh
```
Install the dependencies yourself: R, Tcl/Tk, parted, dosfstools, exfatprogs, ntfs-3g,
e2fsprogs, rsync, polkit, and optionally wimlib (for Windows ISOs with a large install.wim).

Then open **Lily_of_R_Rufus** from your app menu, or run `lily-of-r-rufus`. It asks for your admin password.

## Release a new version
```
git tag v1.0.0 && git push origin v1.0.0
```
GitHub Actions builds the packages and attaches them to the release.
Add a `LICENSE` file with the GPL-3.0 text before publishing.
# lily-of-r-rufus
# lily-of-r-rufus
# lily-of-r-rufus

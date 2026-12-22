#!/usr/bin/env Rscript
# Lily_of_R_Rufus: a Linux USB writer in R, inspired by Rufus (independent rewrite). GPL-3.0.
# Run: sudo -E Rscript lily_of_r_rufus.R
library(tcltk)

CHUNK <- 4 * 1024^2
FAT_MAX <- 2^32 - 1

run <- function(cmd, args = character(), check = TRUE) {
  out <- suppressWarnings(system2(cmd, shQuote(args), stdout = TRUE, stderr = TRUE))
  status <- attr(out, "status")
  if (check && !is.null(status))
    stop(cmd, " failed: ", paste(out, collapse = "\n"), call. = FALSE)
  out
}

# ---- Device detection ----
mounts_of <- function(dev) {
  m <- run("lsblk", c("-ln", "-o", "MOUNTPOINT", dev))
  trimws(m[nzchar(trimws(m))])
}

list_usb <- function() {
  lines <- run("lsblk", c("-bdnP", "-o", "NAME,SIZE,TYPE,TRAN,RM,RO,MODEL,SERIAL"))
  field <- function(l, k) sub(paste0('.*\\b', k, '="([^"]*)".*'), "\\1", l)
  devs <- list()
  for (l in lines) {
    d <- list(path = paste0("/dev/", field(l, "NAME")), size = as.numeric(field(l, "SIZE")),
              model = trimws(field(l, "MODEL")), serial = field(l, "SERIAL"))
    removable <- field(l, "TRAN") == "usb" || field(l, "RM") == "1"
    if (field(l, "TYPE") != "disk" || !removable || field(l, "RO") == "1" || d$size == 0) next
    # never offer a disk that holds the running system
    if (any(mounts_of(d$path) %in% c("/", "/boot", "/boot/efi", "/home", "/usr", "/var", "[SWAP]"))) next
    d$label <- sprintf("%s  %s  (%.1f GB)", d$path, d$model, d$size / 1e9)
    devs[[length(devs) + 1]] <- d
  }
  devs
}

# Re-check right before erasing: names like /dev/sdb can change after replugging
confirm_same <- function(dev) {
  same <- Filter(function(d) d$path == dev$path && d$serial == dev$serial && d$size == dev$size,
                 list_usb())
  if (!length(same)) stop("The drive changed or was removed. Press Refresh.", call. = FALSE)
}

unmount_all <- function(dev) {
  for (m in mounts_of(dev)) run("umount", m)
}

part1 <- function(dev) paste0(dev, if (grepl("[0-9]$", dev)) "p" else "", "1")

# ---- Formatting ----
format_drive <- function(dev, fs, scheme, label) {
  unmount_all(dev)
  run("wipefs", c("-a", dev))
  run("parted", c("-s", dev, "mklabel", if (scheme == "GPT") "gpt" else "msdos"))
  hint <- switch(fs, FAT32 = "fat32", ext4 = "ext4", "ntfs")
  run("parted", c("-s", "-a", "optimal", dev, "mkpart", "primary", hint, "1MiB", "100%"))
  if (scheme == "GPT" && fs != "ext4") run("parted", c("-s", dev, "set", "1", "msftdata", "on"))
  run("partprobe", dev)
  run("udevadm", "settle")
  p <- part1(dev)
  switch(fs,
    FAT32 = run("mkfs.vfat", c("-F", "32", "-n", toupper(substr(label, 1, 11)), p)),
    exFAT = run("mkfs.exfat", c("-n", substr(label, 1, 11), p)),
    NTFS  = run("mkfs.ntfs", c("-Q", "-L", label, p)),
    ext4  = run("mkfs.ext4", c("-F", "-L", substr(label, 1, 16), p)))
  run("udevadm", "settle")
  p
}

# ---- Raw (DD) image writing with verification ----
is_hybrid <- function(img) {
  con <- file(img, "rb")
  on.exit(close(con))
  b <- readBin(con, "raw", 512)
  length(b) == 512 && b[511] == as.raw(0x55) && b[512] == as.raw(0xAA)
}

write_image <- function(img, dev, verify, progress) {
  size <- file.size(img)
  unmount_all(dev)
  src <- file(img, "rb")
  on.exit(close(src))
  out <- file(dev, "r+b", raw = TRUE)
  done <- 0; n <- 0
  repeat {
    buf <- readBin(src, "raw", CHUNK)
    if (!length(buf)) break
    writeBin(buf, out)
    done <- done + length(buf); n <- n + 1
    if (n %% 8 == 0) { flush(out); run("sync", dev) }  # keeps progress honest
    progress(100 * done / size, "Writing")
  }
  close(out)
  run("sync", dev)
  if (verify) {
    run("blockdev", c("--flushbufs", dev))
    a <- file(img, "rb"); b <- file(dev, "rb", raw = TRUE)
    on.exit({ close(a); close(b) }, add = TRUE)
    done <- 0
    repeat {
      x <- readBin(a, "raw", CHUNK)
      if (!length(x)) break
      if (!identical(x, readBin(b, "raw", length(x))))
        stop("Verification FAILED. The drive may be faulty.", call. = FALSE)
      done <- done + length(x)
      progress(100 * done / size, "Verifying")
    }
  }
  run("partprobe", dev, check = FALSE)
}

# ---- Windows installer (UEFI): FAT32 + split install.wim ----
windows_usb <- function(iso, dev, scheme, progress) {
  src <- tempfile("iso"); dst <- tempfile("usb")
  dir.create(src); dir.create(dst)
  on.exit({
    run("umount", dst, check = FALSE); run("umount", src, check = FALSE)
    unlink(c(src, dst), recursive = FALSE)
  })
  run("mount", c("-o", "loop,ro", iso, src))
  wim <- file.path(src, "sources", "install.wim")
  esd <- file.path(src, "sources", "install.esd")
  if (!file.exists(wim) && !file.exists(esd)) stop("This is not a Windows installer ISO.", call. = FALSE)
  if (file.exists(esd) && file.size(esd) > FAT_MAX) stop("install.esd is over 4 GB; unsupported.", call. = FALSE)
  split <- file.exists(wim) && file.size(wim) > FAT_MAX
  if (split && !nzchar(Sys.which("wimlib-imagex"))) stop("Install the wimtools package first.", call. = FALSE)
  progress(5, "Formatting")
  p <- format_drive(dev, "FAT32", scheme, "WINUSB")
  run("mount", c(p, dst))
  progress(15, "Copying files (takes several minutes)")
  run("rsync", c("-rt", "--modify-window=1", if (split) "--exclude=/sources/install.wim",
                 paste0(src, "/"), paste0(dst, "/")))
  if (split) {
    progress(60, "Splitting install.wim")
    run("wimlib-imagex", c("split", wim, file.path(dst, "sources", "install.swm"), "3800"))
  }
  progress(90, "Flushing to drive")
  run("sync")
}

# ---- GUI ----
if (system2("id", "-u", stdout = TRUE) != "0") stop("Run with: sudo -E Rscript lily_of_r_rufus.R")
need <- c("lsblk", "wipefs", "parted", "partprobe", "mkfs.vfat", "mkfs.exfat", "mkfs.ntfs",
          "mkfs.ext4", "rsync", "blockdev", "findmnt", "sha256sum")
missing <- need[!nzchar(Sys.which(need))]
if (length(missing)) stop("Missing commands: ", paste(missing, collapse = ", "))

devices <- list(); busy <- FALSE
win <- tktoplevel()
tkwm.title(win, "Lily_of_R_Rufus")

iso <- tclVar(""); mode <- tclVar("Image (DD)"); fs <- tclVar("FAT32")
scheme <- tclVar("GPT"); label <- tclVar("USB"); verify <- tclVar("1")
pct <- tclVar(0); status <- tclVar("Ready")

combo <- function(var, values)
  ttkcombobox(win, textvariable = var, values = values, state = "readonly", width = 42)
row <- function(text, widget, r)
  tkgrid(ttklabel(win, text = text), widget, sticky = "w", padx = 8, pady = 4, row = r)

dev_box <- ttkcombobox(win, state = "readonly", width = 42)
refresh <- function() {
  if (busy) return(invisible())
  devices <<- list_usb()
  labels <- vapply(devices, function(d) d$label, "")
  tkconfigure(dev_box, values = do.call(tcl, c("list", as.list(labels))))
  if (length(devices)) tcl(dev_box, "current", 0) else tcl(dev_box, "set", "")
}
browse <- function() {
  f <- tclvalue(tkgetOpenFile(filetypes = "{{Disk images} {.iso .img}} {{All files} {*}}"))
  if (nzchar(f)) tclvalue(iso) <- f
}
progress <- function(p, text) {
  tclvalue(pct) <- p
  tclvalue(status) <- sprintf("%s... %d%%", text, floor(p))
  tcl("update")
}
info <- function(msg, icon = "info")
  tkmessageBox(title = "Lily_of_R_Rufus", message = msg, icon = icon, type = "ok")

checksum <- function() {
  f <- tclvalue(iso)
  if (busy || !file.exists(f)) return(invisible())
  tclvalue(status) <- "Computing SHA-256..."; tcl("update")
  hash <- sub(" .*", "", run("sha256sum", f)[1])
  tclvalue(status) <- "Ready"
  info(paste("SHA-256:", hash, sep = "\n"))
}

start <- function() {
  if (busy) return(invisible())
  i <- as.integer(tclvalue(tcl(dev_box, "current"))) + 1
  if (i < 1) return(info("Select a USB drive.", "warning"))
  dev <- devices[[i]]; m <- tclvalue(mode); img <- tclvalue(iso)
  if (m != "Format only") {
    if (!file.exists(img)) return(info("Select an image file.", "warning"))
    source_dev <- run("findmnt", c("-n", "-o", "SOURCE", "-T", img))[1]
    if (startsWith(source_dev, dev$path)) return(info("The image is stored on the target drive.", "error"))
    if (file.size(img) > dev$size) return(info("The image is larger than the drive.", "error"))
  }
  if (m == "Image (DD)" && !is_hybrid(img)) {
    q <- "This image has no boot sector and may not boot in DD mode (Windows ISOs need Windows mode). Continue?"
    if (tclvalue(tkmessageBox(message = q, icon = "warning", type = "yesno", default = "no")) != "yes") return()
  }
  q <- sprintf("ALL DATA will be erased on:\n%s\nSerial: %s\n\nContinue?", dev$label, dev$serial)
  if (tclvalue(tkmessageBox(message = q, icon = "warning", type = "yesno", default = "no")) != "yes") return()

  busy <<- TRUE
  tkconfigure(start_btn, state = "disabled")
  on.exit({ busy <<- FALSE; tkconfigure(start_btn, state = "normal") })
  tryCatch({
    confirm_same(dev)
    progress(0, "Starting")
    if (m == "Image (DD)") write_image(img, dev$path, tclvalue(verify) == "1", progress)
    else if (m == "Windows installer (UEFI)") windows_usb(img, dev$path, tclvalue(scheme), progress)
    else format_drive(dev$path, tclvalue(fs), tclvalue(scheme), tclvalue(label))
    progress(100, "Done")
    info("Finished. You can now remove the drive.")
  }, error = function(e) {
    tclvalue(status) <- "Failed"
    info(conditionMessage(e), "error")
  })
}

row("Device", dev_box, 0)
row("", ttkbutton(win, text = "Refresh", command = refresh), 1)
row("Mode", combo(mode, c("Image (DD)", "Windows installer (UEFI)", "Format only")), 2)
row("Image", ttkentry(win, textvariable = iso, width = 45), 3)
row("", ttkbutton(win, text = "Browse...", command = browse), 4)
row("", ttkbutton(win, text = "SHA-256", command = checksum), 5)
row("Partition scheme", combo(scheme, c("GPT", "MBR")), 6)
row("File system", combo(fs, c("FAT32", "exFAT", "NTFS", "ext4")), 7)
row("Volume label", ttkentry(win, textvariable = label, width = 45), 8)
row("", ttkcheckbutton(win, text = "Verify after writing (DD)", variable = verify), 9)
row("Progress", ttkprogressbar(win, variable = pct, maximum = 100, length = 320), 10)
row("Status", ttklabel(win, textvariable = status), 11)
start_btn <- ttkbutton(win, text = "START", command = start)
row("", start_btn, 12)

tcl("wm", "protocol", win, "WM_DELETE_WINDOW", function() if (!busy) tkdestroy(win))
refresh()
tkwait.window(win)

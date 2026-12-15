.pragma library

const MAX_OUTPUT_BYTES = 131072
const MAX_LINES = 512
const MAX_DISKS = 16
const MAX_SOURCE_LENGTH = 80
const MAX_MOUNT_LENGTH = 1024

const IGNORED_FSTYPES = {
  "autofs": true,
  "binfmt_misc": true,
  "bpf": true,
  "cgroup": true,
  "cgroup2": true,
  "configfs": true,
  "debugfs": true,
  "devpts": true,
  "devtmpfs": true,
  "efivarfs": true,
  "erofs": true,
  "fuse.appimage": true,
  "fuse.doc": true,
  "fuse.gvfsd-fuse": true,
  "fuse.lxcfs": true,
  "fuse.portal": true,
  "fuse.revokefs-fuse": true,
  "fuse.snapfuse": true,
  "fuse.squashfuse": true,
  "fusectl": true,
  "hugetlbfs": true,
  "iso9660": true,
  "mqueue": true,
  "nsfs": true,
  "overlay": true,
  "overlayfs": true,
  "proc": true,
  "pstore": true,
  "ramfs": true,
  "rpc_pipefs": true,
  "securityfs": true,
  "squashfs": true,
  "swap": true,
  "sysfs": true,
  "tmpfs": true,
  "tracefs": true,
  "udf": true,
  "zram": true
}

const ALLOWED_NON_DEV_FSTYPES = {
  "bcachefs": true,
  "zfs": true
}

const IGNORED_DEVICE_PREFIXES = [
  "/dev/loop",
  "/dev/zram",
  "/dev/ram",
  "/dev/sr"
]

function clamp(value, min, max) {
  const n = Number(value)
  if (!isFinite(n)) return min
  return Math.max(min, Math.min(max, n))
}

function normalizeSettings(settings) {
  const src = settings && typeof settings === "object" ? settings : {}

  const rawInterval = src.refreshIntervalSec === undefined || src.refreshIntervalSec === null
    ? 60 : Number(src.refreshIntervalSec)
  const refreshIntervalSec = isFinite(rawInterval)
    ? Math.round(clamp(rawInterval, 15, 600)) : 60

  const rawThreshold = src.warningThreshold === undefined || src.warningThreshold === null
    ? 90 : Number(src.warningThreshold)
  const warningThreshold = isFinite(rawThreshold)
    ? Math.round(clamp(rawThreshold, 50, 99)) : 90

  const rawUnits = String(src.unitSystem || "binary").trim().toLowerCase()
  const unitSystem = rawUnits === "decimal" ? "decimal" : "binary"

  const rawPrimary = String(src.primaryMount || "/").trim()
  const primaryMount = isSafeMountPath(rawPrimary) ? rawPrimary : "/"

  const rawScope = String(src.barScope || "total").trim().toLowerCase()
  const barScope = rawScope === "primary" ? "primary" : "total"

  return {
    refreshIntervalSec: refreshIntervalSec,
    warningThreshold: warningThreshold,
    unitSystem: unitSystem,
    primaryMount: primaryMount,
    barScope: barScope
  }
}

function isSafeMountPath(value) {
  if (typeof value !== "string") return false
  if (value.length === 0 || value.length > MAX_MOUNT_LENGTH) return false
  if (value.charAt(0) !== "/") return false
  if (/[\x00-\x1f\x7f]/.test(value)) return false
  return true
}

function shellQuote(value) {
  return "'" + String(value || "").replace(/'/g, "'\\''") + "'"
}

// Neutralizes ASCII control characters and angle-bracket markup so dynamic
// mount/device strings can never trigger Qt AutoText rich-text parsing in
// shared shell sinks (bar tooltips, notifications).
function sanitizePlainText(value, maxLen) {
  const limit = isFinite(Number(maxLen)) && Number(maxLen) > 0 ? Math.floor(Number(maxLen)) : 120
  let s = String(value === undefined || value === null ? "" : value)
  s = s.replace(/[\r\n\t]+/g, " ")
  s = s.replace(/[\x00-\x1f\x7f]/g, "")
  s = s.replace(/</g, "\u2039").replace(/>/g, "\u203A")
  if (s.length > limit) s = s.substring(0, limit - 1) + "\u2026"
  return s
}

function hasPathPrefix(mount, prefix) {
  return mount === prefix || mount.indexOf(prefix + "/") === 0
}

function isIgnoredMount(mount) {
  if (hasPathPrefix(mount, "/dev")) return true
  if (hasPathPrefix(mount, "/proc")) return true
  if (hasPathPrefix(mount, "/sys")) return true
  if (hasPathPrefix(mount, "/snap")) return true
  if (hasPathPrefix(mount, "/var/lib/docker")) return true
  if (hasPathPrefix(mount, "/var/lib/containers")) return true
  if (hasPathPrefix(mount, "/var/lib/flatpak")) return true
  // Keep external removable media mounted by udisks2 at /run/media/<user>/<label>.
  if (mount === "/run") return true
  if (mount.indexOf("/run/") === 0 && mount.indexOf("/run/media/") !== 0) return true
  return false
}

function isIgnoredDevice(source) {
  for (let i = 0; i < IGNORED_DEVICE_PREFIXES.length; i++) {
    if (source.indexOf(IGNORED_DEVICE_PREFIXES[i]) === 0) return true
  }
  return false
}

function isIgnoredFstype(fstype) {
  if (!fstype) return false
  const lower = fstype.toLowerCase()
  if (IGNORED_FSTYPES[lower]) return true
  if (lower.indexOf("cgroup") === 0) return true
  if (lower.indexOf("fuse.gvfs") === 0) return true
  if (lower.indexOf("fuse.portal") === 0) return true
  if (lower.indexOf("fuse.doc") === 0) return true
  if (lower.indexOf("fuse.snap") === 0) return true
  if (lower.indexOf("fuse.squash") === 0) return true
  if (lower.indexOf("fuse.appimage") === 0) return true
  if (lower.indexOf("fuse.lxcfs") === 0) return true
  return false
}

function isRealFilesystem(source, fstype) {
  if (!source) return false
  if (isIgnoredFstype(fstype)) return false
  if (source.indexOf("/dev/") === 0) {
    return !isIgnoredDevice(source)
  }
  if (fstype && ALLOWED_NON_DEV_FSTYPES[fstype.toLowerCase()]) {
    return true
  }
  return false
}

function mountPriority(mount) {
  if (mount === "/") return 0
  if (mount === "/home") return 1
  if (hasPathPrefix(mount, "/run/media") || hasPathPrefix(mount, "/media") || hasPathPrefix(mount, "/mnt")) return 2
  if (hasPathPrefix(mount, "/boot")) return 4
  return 3
}

function mountDepth(mount) {
  if (mount === "/") return 0
  return mount.split("/").filter(function(part) { return part.length > 0 }).length
}

function preferMount(candidate, existing) {
  const cPrio = mountPriority(candidate)
  const ePrio = mountPriority(existing)
  if (cPrio !== ePrio) return cPrio < ePrio
  const cDepth = mountDepth(candidate)
  const eDepth = mountDepth(existing)
  if (cDepth !== eDepth) return cDepth < eDepth
  if (candidate.length !== existing.length) return candidate.length < existing.length
  return candidate < existing
}

function compareDisks(a, b) {
  const aPrio = mountPriority(a.mount)
  const bPrio = mountPriority(b.mount)
  if (aPrio !== bPrio) return aPrio - bPrio
  if (a.mount < b.mount) return -1
  if (a.mount > b.mount) return 1
  return 0
}

// Parses `df -l -B1 --output=source,fstype,size,used,avail,pcent,target`
// (and gracefully accepts 6-column output without fstype).
function parseDf(text) {
  const raw = String(text || "")
  if (raw.length > MAX_OUTPUT_BYTES) {
    return { ok: false, errorKey: "storage.errorTooLarge", disks: [] }
  }

  const lines = raw.split(/\r?\n/)
  const seen = Object.create(null)
  const result = []

  // Match 7-column output first (with fstype), then 6-column fallback.
  // Mount targets on Linux always begin with '/', which lets us preserve
  // consecutive spaces inside mount names verbatim.
  const re7 = /^\s*(.+?)\s+(\S+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+%|-)\s+(\/.*)$/
  const re6 = /^\s*(.+?)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+%|-)\s+(\/.*)$/

  const limit = Math.min(lines.length, MAX_LINES)
  for (let i = 1; i < limit; i++) {
    const line = lines[i]
    if (!line || line.trim() === "") continue

    let source = ""
    let fstype = ""
    let sizeStr = ""
    let usedStr = ""
    let availStr = ""
    let pcentStr = ""
    let mount = ""

    const m7 = line.match(re7)
    if (m7) {
      source = m7[1].trim()
      fstype = m7[2].trim()
      sizeStr = m7[3]
      usedStr = m7[4]
      availStr = m7[5]
      pcentStr = m7[6]
      mount = m7[7]
    } else {
      const m6 = line.match(re6)
      if (!m6) continue
      source = m6[1].trim()
      fstype = ""
      sizeStr = m6[2]
      usedStr = m6[3]
      availStr = m6[4]
      pcentStr = m6[5]
      mount = m6[6]
    }

    if (source.length > MAX_SOURCE_LENGTH) source = source.substring(0, MAX_SOURCE_LENGTH)
    if (!isSafeMountPath(mount)) continue
    if (isIgnoredMount(mount)) continue
    if (!isRealFilesystem(source, fstype)) continue

    const size = Number(sizeStr)
    const used = Number(usedStr)
    const avail = Number(availStr)
    if (!isFinite(size) || size <= 0 || !isFinite(used) || used < 0 || !isFinite(avail) || avail < 0) {
      continue
    }

    let percent = NaN
    if (pcentStr !== "-") {
      percent = Number(pcentStr.replace("%", ""))
    }
    if (!isFinite(percent) || percent < 0 || percent > 100) {
      const denom = used + avail > 0 ? used + avail : size
      percent = (used / denom) * 100
    }
    percent = clamp(percent, 0, 100)

    const entry = {
      source: source,
      fstype: fstype.substring(0, 24),
      size: size,
      used: used,
      avail: avail,
      percent: percent,
      mount: mount
    }

    const dedupeKey = source
    const existingIndex = seen[dedupeKey]
    if (existingIndex === undefined) {
      seen[dedupeKey] = result.length
      result.push(entry)
    } else if (preferMount(mount, result[existingIndex].mount)) {
      result[existingIndex] = entry
    }
  }

  result.sort(compareDisks)

  if (result.length === 0) {
    return { ok: false, errorKey: "storage.errorNoDisks", disks: [] }
  }

  return {
    ok: true,
    errorKey: "",
    disks: result.slice(0, MAX_DISKS)
  }
}

function isListLike(value) {
  return value !== null && value !== undefined && typeof value === "object"
    && typeof value.length === "number" && value.length >= 0
}

function pickPrimaryDisk(disks, preferredMount) {
  if (!isListLike(disks) || disks.length === 0) return null

  const pref = typeof preferredMount === "string" ? preferredMount.trim() : ""
  if (pref !== "") {
    for (let i = 0; i < disks.length; i++) {
      if (disks[i] && disks[i].mount === pref) return disks[i]
    }
  }
  for (let i = 0; i < disks.length; i++) {
    if (disks[i] && disks[i].mount === "/") return disks[i]
  }
  return disks[0]
}

function isInternalStorageMount(mount) {
  if (!mount) return false
  if (hasPathPrefix(mount, "/boot")) return false
  if (hasPathPrefix(mount, "/run/media")) return false
  if (hasPathPrefix(mount, "/media")) return false
  return true
}

// Aggregates total remaining/used/total storage across internal SSD/HDD drives
// (excluding EFI /boot partitions and removable /run/media mounts, and counting
// each shared ZFS pool once so sibling datasets aren't double-counted).
function summarizeStorage(disks, preferredMount, scope) {
  const primary = pickPrimaryDisk(disks, preferredMount)
  if (!isListLike(disks) || disks.length === 0) {
    return {
      avail: 0,
      used: 0,
      size: 0,
      percent: 0,
      driveCount: 0,
      primary: null,
      valid: false
    }
  }

  if (scope === "primary" && primary) {
    return {
      avail: Number(primary.avail) || 0,
      used: Number(primary.used) || 0,
      size: Number(primary.size) || 0,
      percent: Number(primary.percent) || 0,
      driveCount: 1,
      primary: primary,
      valid: true
    }
  }

  const seenPools = Object.create(null)
  let totalAvail = 0
  let totalUsed = 0
  let totalSize = 0
  let driveCount = 0

  for (let i = 0; i < disks.length; i++) {
    const d = disks[i]
    if (!d || !isInternalStorageMount(d.mount)) continue
    const fstype = String(d.fstype || "").toLowerCase()
    const source = String(d.source || "")
    if (fstype === "zfs" && source !== "") {
      const pool = source.split("/")[0]
      if (seenPools[pool]) continue
      seenPools[pool] = true
    }
    const sz = Number(d.size)
    const us = Number(d.used)
    const av = Number(d.avail)
    if (!isFinite(sz) || sz <= 0 || !isFinite(av) || av < 0) continue
    totalSize += sz
    totalUsed += (isFinite(us) && us >= 0) ? us : 0
    totalAvail += av
    driveCount++
  }

  // Fallback to primary disk if the machine only has non-internal mounts.
  if (driveCount === 0 && primary) {
    return {
      avail: Number(primary.avail) || 0,
      used: Number(primary.used) || 0,
      size: Number(primary.size) || 0,
      percent: Number(primary.percent) || 0,
      driveCount: 1,
      primary: primary,
      valid: true
    }
  }

  const denom = totalUsed + totalAvail > 0 ? totalUsed + totalAvail : totalSize
  const percent = denom > 0 ? clamp((totalUsed / denom) * 100, 0, 100) : 0
  return {
    avail: totalAvail,
    used: totalUsed,
    size: totalSize,
    percent: percent,
    driveCount: driveCount,
    primary: primary,
    valid: driveCount > 0
  }
}

function isLowSpace(disk, threshold) {
  if (!disk) return false
  const limit = clamp(threshold === undefined ? 90 : threshold, 50, 99)
  const pct = Number(disk.percent)
  const avail = Number(disk.avail)
  if (isFinite(pct) && pct >= limit) return true
  if (isFinite(avail) && avail <= 0 && Number(disk.size) > 0) return true
  return false
}

// Returns "urgent", "warning", or "normal" so UI surfaces map cleanly onto
// Omarchy's Color.urgent, Color.warning, and Color.accent theme roles.
function usageSeverity(disk, threshold) {
  if (!disk) return "normal"
  if (isLowSpace(disk, threshold)) return "urgent"
  const limit = clamp(threshold === undefined ? 90 : threshold, 50, 99)
  const caution = Math.min(limit - 1, Math.max(50, Math.min(75, limit - 10)))
  const pct = Number(disk.percent)
  if (isFinite(pct) && pct >= caution) return "warning"
  return "normal"
}

function defaultFormatNumber(value, decimals) {
  const d = isFinite(Number(decimals)) && Number(decimals) >= 0 ? Math.floor(Number(decimals)) : 0
  return Number(value).toFixed(d)
}

function formatBytes(value, unitSystem, formatNumberFn) {
  let n = Number(value)
  if (!isFinite(n) || n < 0) return "\u2013"

  // Default uses Windows-style 1024-byte steps with familiar GB/MB/TB labels.
  const binary = unitSystem !== "decimal"
  const base = binary ? 1024 : 1000
  const units = ["B", "KB", "MB", "GB", "TB", "PB", "EB"]

  let i = 0
  while (n >= base && i < units.length - 1) {
    n = n / base
    i++
  }

  let decimals = i === 0 ? 0 : 1
  // Promote rounding boundary (e.g. 1023.96 KB -> 1.0 MB instead of 1024.0 KB).
  if (i < units.length - 1 && Number(n.toFixed(decimals)) >= base) {
    n = n / base
    i++
    decimals = 1
  }

  const fmt = typeof formatNumberFn === "function" ? formatNumberFn : defaultFormatNumber
  return fmt(n, decimals) + units[i]
}

// Compact single-letter unit format for 28px vertical bars (e.g. "188G", "4.2G").
function formatCompactBytes(value, unitSystem, formatNumberFn) {
  let n = Number(value)
  if (!isFinite(n) || n < 0) return "\u2013"

  const binary = unitSystem !== "decimal"
  const base = binary ? 1024 : 1000
  const units = ["B", "K", "M", "G", "T", "P", "E"]

  let i = 0
  while (n >= base && i < units.length - 1) {
    n = n / base
    i++
  }

  let decimals = (i === 0 || n >= 10) ? 0 : 1
  if (i < units.length - 1 && Number(n.toFixed(decimals)) >= base) {
    n = n / base
    i++
    decimals = n >= 10 ? 0 : 1
  }

  const fmt = typeof formatNumberFn === "function" ? formatNumberFn : defaultFormatNumber
  return fmt(n, decimals) + units[i]
}

function statusTimeInfo(lastScanMs, nowMs) {
  if (!(Number(lastScanMs) > 0)) return { key: "", value: 0 }
  const seconds = Math.max(0, Math.floor((Number(nowMs) - Number(lastScanMs)) / 1000))
  if (seconds < 5) return { key: "storage.updatedJustNow", value: 0 }
  if (seconds < 60) return { key: "storage.updatedSeconds", value: seconds }
  if (seconds < 3600) return { key: "storage.updatedMinutes", value: Math.floor(seconds / 60) }
  if (seconds < 86400) return { key: "storage.updatedHours", value: Math.floor(seconds / 3600) }
  return { key: "storage.updatedDays", value: Math.floor(seconds / 86400) }
}

import assert from "node:assert/strict"
import fs from "node:fs"
import path from "node:path"
import vm from "node:vm"
import { fileURLToPath } from "node:url"

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const pluginRoot = path.resolve(__dirname, "..")
const modelSource = fs.readFileSync(path.join(pluginRoot, "StorageModel.js"), "utf8")

// Load QML `.pragma library` module into an isolated VM context so we test the
// exact code QML imports without duplicating logic.
function loadModel() {
  const stripped = modelSource.replace(/^\s*\.pragma\s+library\s*\r?\n/, "")
  const wrapped = `${stripped}
;({
  normalizeSettings,
  isSafeMountPath,
  shellQuote,
  sanitizePlainText,
  parseDf,
  pickPrimaryDisk,
  summarizeStorage,
  isLowSpace,
  usageSeverity,
  formatBytes,
  formatCompactBytes,
  statusTimeInfo
})`
  return vm.runInNewContext(wrapped, {})
}

const M = loadModel()
const plain = (v) => JSON.parse(JSON.stringify(v))

let passed = 0
function test(name, fn) {
  fn()
  passed++
  console.log(`  ok  ${name}`)
}

console.log("Running StorageModel edge-case test suite...")

test("parses realistic Arch/Omarchy Btrfs + EFI df output and deduplicates subvolumes", () => {
  const sample = [
    "Filesystem       Type        1B-blocks        Used        Avail Use% Mounted on",
    "dev              devtmpfs   7995944960           0   7995944960   0% /dev",
    "run              tmpfs      8059187200    13508608   8045674496   1% /run",
    "efivarfs         efivarfs       131072       49613        76339  40% /sys/firmware/efi/efivars",
    "/dev/mapper/root btrfs    253893804032 50418098176 201702973440  20% /var/log",
    "/dev/mapper/root btrfs    253893804032 50418098176 201702973440  20% /home",
    "/dev/mapper/root btrfs    253893804032 50418098176 201702973440  20% /",
    "/dev/mapper/root btrfs    253893804032 50418098176 201702973440  20% /run/omarchy-boot/top",
    "/dev/nvme0n1p1   vfat       2143281152   135561216   2007719936   7% /boot",
    "tmpfs            tmpfs      8059191296   153190400   7906000896   2% /tmp"
  ].join("\n")

  const res = M.parseDf(sample)
  assert.equal(res.ok, true)
  assert.equal(res.errorKey, "")
  assert.equal(res.disks.length, 2)
  assert.equal(res.disks[0].mount, "/")
  assert.equal(res.disks[0].fstype, "btrfs")
  assert.equal(res.disks[0].percent, 20)
  assert.equal(res.disks[1].mount, "/boot")
  assert.equal(res.disks[1].fstype, "vfat")
})

test("includes removable drives under /run/media while excluding internal /run mounts", () => {
  const sample = [
    "Filesystem       Type        1B-blocks        Used        Avail Use% Mounted on",
    "/dev/nvme0n1p2   ext4     500000000000 100000000000 375000000000  21% /",
    "/dev/sda1        exfat    128000000000  64000000000  64000000000  50% /run/media/abaidullah/My  USB  Drive",
    "/dev/nvme0n1p2   ext4     500000000000 100000000000 375000000000  21% /run/omarchy-boot/top",
    "/dev/sdb1        fuseblk 1000000000000 920000000000  80000000000  92% /mnt/Windows Data"
  ].join("\n")

  const res = M.parseDf(sample)
  assert.equal(res.ok, true)
  assert.equal(res.disks.length, 3)
  assert.equal(res.disks[0].mount, "/")
  // Preserves exact consecutive spaces in mount path for xdg-open
  assert.equal(res.disks[1].mount, "/mnt/Windows Data")
  assert.equal(res.disks[2].mount, "/run/media/abaidullah/My  USB  Drive")
})

test("excludes snap squashfs loop devices, optical drives, zram, docker, and virtual mounts", () => {
  const sample = [
    "Filesystem     Type      1B-blocks       Used      Avail Use% Mounted on",
    "/dev/loop0     squashfs   67108864   67108864          0 100% /snap/core22/1",
    "/dev/loop1     ext4      100000000   50000000   50000000  50% /mnt/loopimg",
    "/dev/sr0       iso9660   700000000  700000000          0 100% /run/media/user/CDROM",
    "/dev/zram0     ext4     4000000000  100000000 3900000000   3% /var/zram",
    "/dev/sda2      ext4     5000000000 2000000000 3000000000  40% /var/lib/docker/overlay2/abc",
    "/dev/sda1      ext4    50000000000 1000000000 49000000000  2% /system",
    "/dev/sda3      ext4    80000000000 4000000000 76000000000  5% /development"
  ].join("\n")

  const res = M.parseDf(sample)
  assert.equal(res.ok, true)
  // /system and /development must NOT be falsely rejected by /sys or /dev prefix checks
  assert.deepEqual(plain(res.disks.map(d => d.mount)), ["/development", "/system"])
})

test("supports ZFS datasets and bcachefs without /dev/ prefix", () => {
  const sample = [
    "Filesystem          Type     1B-blocks         Used        Avail Use% Mounted on",
    "zroot/ROOT/default  zfs   500000000000 125000000000 375000000000  25% /",
    "zroot/home          zfs   500000000000 250000000000 250000000000  50% /home",
    "UUID=abcd:efgh      bcachefs 1000000000000 400000000000 600000000000 40% /mnt/fast"
  ].join("\n")

  const res = M.parseDf(sample)
  assert.equal(res.ok, true)
  assert.deepEqual(plain(res.disks.map(d => d.mount)), ["/", "/home", "/mnt/fast"])
})

test("handles root appearing after 20+ other mounts without dropping it", () => {
  const lines = ["Filesystem Type 1B-blocks Used Avail Use% Mounted on"]
  for (let i = 1; i <= 25; i++) {
    lines.push(`/dev/sd${String.fromCharCode(96 + i)}1 ext4 100000000000 10000000000 90000000000 10% /mnt/disk${String(i).padStart(2, "0")}`)
  }
  lines.push("/dev/nvme0n1p1 btrfs 500000000000 100000000000 400000000000 20% /")
  const res = M.parseDf(lines.join("\n"))
  assert.equal(res.ok, true)
  assert.equal(res.disks[0].mount, "/")
  assert.equal(res.disks.length, 16)
})

test("handles '-' percent and legacy 6-column df format cleanly", () => {
  const sample = [
    "Filesystem 1B-blocks Used Avail Use% Mounted on",
    "/dev/sda1 1000000000 250000000 750000000 - /"
  ].join("\n")
  const res = M.parseDf(sample)
  assert.equal(res.ok, true)
  assert.equal(res.disks[0].mount, "/")
  assert.equal(Math.round(res.disks[0].percent), 25)
})

test("rejects oversized output, empty output, and malformed rows safely", () => {
  const tooLarge = "a".repeat(140000)
  assert.deepEqual(plain(M.parseDf(tooLarge)), { ok: false, errorKey: "storage.errorTooLarge", disks: [] })
  assert.deepEqual(plain(M.parseDf("")), { ok: false, errorKey: "storage.errorNoDisks", disks: [] })
  assert.deepEqual(plain(M.parseDf("Filesystem Type 1B-blocks Used Avail Use% Mounted on\n")), {
    ok: false,
    errorKey: "storage.errorNoDisks",
    disks: []
  })
  const zeroSize = "Filesystem Type 1B-blocks Used Avail Use% Mounted on\n/dev/sda1 ext4 0 0 0 - /\n"
  assert.equal(M.parseDf(zeroSize).ok, false)
})

test("formatBytes handles rounding boundaries, zero, negative, NaN, default 1024 binary GB, and decimal GB", () => {
  assert.equal(M.formatBytes(0), "0B")
  assert.equal(M.formatBytes(1024), "1.0KB")
  assert.equal(M.formatBytes(201686290432), "187.8GB")
  assert.equal(M.formatBytes(1024 * 1024 * 1024, "binary"), "1.0GB")
  assert.equal(M.formatBytes(1024 * 1024 - 1, "binary"), "1.0MB")
  assert.equal(M.formatBytes(999, "decimal"), "999B")
  assert.equal(M.formatBytes(1000, "decimal"), "1.0KB")
  // Boundary regression: 999.96 KB must promote to 1.0 MB, never 1000.0 KB
  assert.equal(M.formatBytes(999960, "decimal"), "1.0MB")
  assert.equal(M.formatBytes(999960000, "decimal"), "1.0GB")
  assert.equal(M.formatBytes(201702973440, "decimal"), "201.7GB")
  assert.equal(M.formatBytes(-5), "\u2013")
  assert.equal(M.formatBytes(NaN), "\u2013")
  assert.equal(M.formatBytes(Infinity), "\u2013")
})

test("formatCompactBytes fits narrow vertical bars and promotes boundaries", () => {
  assert.equal(M.formatCompactBytes(201686290432), "188G")
  assert.equal(M.formatCompactBytes(4.25 * 1024 * 1024 * 1024), "4.3G")
  assert.equal(M.formatCompactBytes(201702973440, "decimal"), "202G")
  assert.equal(M.formatCompactBytes(999600000, "decimal"), "1.0G")
  assert.equal(M.formatCompactBytes(512), "512B")
})

test("isLowSpace and usageSeverity map cleanly to Omarchy accent, warning, and urgent tiers", () => {
  assert.equal(M.isLowSpace({ size: 1000, avail: 200, percent: 80 }, 90), false)
  assert.equal(M.isLowSpace({ size: 1000, avail: 100, percent: 90 }, 90), true)
  assert.equal(M.isLowSpace({ size: 1000, avail: 200, percent: 80 }, 80), true)
  // ext4 5% root-reserved case: 0 available bytes even if percent < threshold
  assert.equal(M.isLowSpace({ size: 1000, avail: 0, percent: 85 }, 90), true)
  assert.equal(M.isLowSpace(null, 90), false)

  assert.equal(M.usageSeverity({ size: 1000, avail: 500, percent: 50 }, 90), "normal")
  assert.equal(M.usageSeverity({ size: 1000, avail: 200, percent: 80 }, 90), "warning")
  assert.equal(M.usageSeverity({ size: 1000, avail: 80, percent: 92 }, 90), "urgent")
  assert.equal(M.usageSeverity({ size: 1000, avail: 0, percent: 70 }, 90), "urgent")
})

test("pickPrimaryDisk honors primaryMount setting with clean fallback to / then first disk", () => {
  const disks = [{ mount: "/" }, { mount: "/home" }, { mount: "/boot" }]
  assert.equal(M.pickPrimaryDisk(disks, "/home").mount, "/home")
  assert.equal(M.pickPrimaryDisk(disks, "/missing").mount, "/")
  assert.equal(M.pickPrimaryDisk([{ mount: "/data" }], "/").mount, "/data")
  assert.equal(M.pickPrimaryDisk([], "/"), null)
  // QML QVariantList / JSValue list-like object where Array.isArray() is false
  const qmlList = { 0: { mount: "/boot" }, 1: { mount: "/" }, length: 2 }
  assert.equal(M.pickPrimaryDisk(qmlList, "/").mount, "/")
})

test("summarizeStorage sums internal SSD/HDD remaining space excluding /boot, removable media, and duplicate ZFS pools", () => {
  const mixed = [
    { source: "/dev/mapper/root", fstype: "btrfs", size: 253893804032, used: 50418098176, avail: 201702973440, percent: 20, mount: "/" },
    { source: "/dev/nvme1n1p1", fstype: "ext4", size: 1000000000000, used: 500000000000, avail: 500000000000, percent: 50, mount: "/mnt/Data" },
    { source: "/dev/sda1", fstype: "exfat", size: 128000000000, used: 44800000000, avail: 83200000000, percent: 35, mount: "/run/media/abaidullah/Backup SSD" },
    { source: "/dev/nvme0n1p1", fstype: "vfat", size: 2143281152, used: 135561216, avail: 2007719936, percent: 7, mount: "/boot" }
  ]
  const total = M.summarizeStorage(mixed, "/", "total")
  assert.equal(total.valid, true)
  assert.equal(total.driveCount, 2)
  assert.equal(total.avail, 201702973440 + 500000000000)

  const primaryOnly = M.summarizeStorage(mixed, "/", "primary")
  assert.equal(primaryOnly.valid, true)
  assert.equal(primaryOnly.driveCount, 1)
  assert.equal(primaryOnly.avail, 201702973440)

  // Shared ZFS pool datasets must not double-count pool free space
  const zfs = [
    { source: "zroot/ROOT/default", fstype: "zfs", size: 500000000000, used: 100000000000, avail: 400000000000, percent: 20, mount: "/" },
    { source: "zroot/home", fstype: "zfs", size: 500000000000, used: 100000000000, avail: 400000000000, percent: 20, mount: "/home" },
    { source: "tank/media", fstype: "zfs", size: 2000000000000, used: 500000000000, avail: 1500000000000, percent: 25, mount: "/mnt/media" }
  ]
  const zfsTotal = M.summarizeStorage(zfs, "/", "total")
  assert.equal(zfsTotal.driveCount, 2)
  assert.equal(zfsTotal.avail, 1900000000000)

  // Single internal SSD + /boot returns exact SSD free space (excludes /boot)
  const singleSsd = [mixed[0], mixed[3]]
  const singleSum = M.summarizeStorage(singleSsd, "/", "total")
  assert.equal(singleSum.driveCount, 1)
  assert.equal(singleSum.avail, 201702973440)
})

test("normalizeSettings clamps invalid, missing, and out-of-range settings", () => {
  assert.deepEqual(plain(M.normalizeSettings(null)), {
    refreshIntervalSec: 60,
    warningThreshold: 90,
    unitSystem: "binary",
    primaryMount: "/",
    barScope: "total"
  })
  assert.deepEqual(plain(M.normalizeSettings({
    refreshIntervalSec: 5,
    warningThreshold: 120,
    unitSystem: "decimal",
    primaryMount: "/home",
    barScope: "primary"
  })), {
    refreshIntervalSec: 15,
    warningThreshold: 99,
    unitSystem: "decimal",
    primaryMount: "/home",
    barScope: "primary"
  })
  assert.deepEqual(plain(M.normalizeSettings({
    refreshIntervalSec: 9999,
    warningThreshold: 10,
    unitSystem: "weird",
    primaryMount: "relative/path",
    barScope: "invalid"
  })), {
    refreshIntervalSec: 600,
    warningThreshold: 50,
    unitSystem: "binary",
    primaryMount: "/",
    barScope: "total"
  })
})

test("UI safety: neutralizes markup-shaped input and control chars for shared tooltip sinks", () => {
  const malicious = "/mnt/<img src=\"https://example.invalid/tracker\">\n<b>hi</b>\x00"
  const safe = M.sanitizePlainText(malicious, 120)
  assert.equal(safe.includes("<"), false, "no raw '<' may reach shared AutoText tooltip sinks")
  assert.equal(safe.includes(">"), false, "no raw '>' may reach shared AutoText tooltip sinks")
  assert.equal(/[\x00-\x1f\x7f]/.test(safe), false, "no ASCII control characters allowed")
  assert.equal(safe.includes("\u2039img"), true)
})

test("path safety & shellQuote protect xdg-open from injection and unsafe paths", () => {
  assert.equal(M.isSafeMountPath("/"), true)
  assert.equal(M.isSafeMountPath("/run/media/user/My Drive"), true)
  assert.equal(M.isSafeMountPath("relative/path"), false)
  assert.equal(M.isSafeMountPath("-flag"), false)
  assert.equal(M.isSafeMountPath("/mnt/bad\npath"), false)
  assert.equal(M.isSafeMountPath("/mnt/bad\x00path"), false)
  assert.equal(M.shellQuote("/mnt/it's $(id)"), "'/mnt/it'\\''s $(id)'")
})

test("statusTimeInfo formats just now, seconds, minutes, hours, and days", () => {
  const t = 1_700_000_000_000
  assert.deepEqual(plain(M.statusTimeInfo(0, t)), { key: "", value: 0 })
  assert.deepEqual(plain(M.statusTimeInfo(t - 2000, t)), { key: "storage.updatedJustNow", value: 0 })
  assert.deepEqual(plain(M.statusTimeInfo(t - 25000, t)), { key: "storage.updatedSeconds", value: 25 })
  assert.deepEqual(plain(M.statusTimeInfo(t - 180000, t)), { key: "storage.updatedMinutes", value: 3 })
  assert.deepEqual(plain(M.statusTimeInfo(t - 7200000, t)), { key: "storage.updatedHours", value: 2 })
  assert.deepEqual(plain(M.statusTimeInfo(t - 172800000, t)), { key: "storage.updatedDays", value: 2 })
})

test("manifest, i18n keys, and QML textFormat safety invariants hold", () => {
  const manifest = JSON.parse(fs.readFileSync(path.join(pluginRoot, "manifest.json"), "utf8"))
  assert.equal(manifest.schemaVersion, 1)
  assert.equal(manifest.id, "io.github.abaidullah9.storage")
  assert.equal(manifest.entryPoints.barWidget, "Widget.qml")

  const en = JSON.parse(fs.readFileSync(path.join(pluginRoot, "i18n/en.json"), "utf8"))
  const qml = fs.readFileSync(path.join(pluginRoot, "Widget.qml"), "utf8")

  // Verify every strings.t("storage.xxx") referenced in Widget.qml exists in i18n/en.json
  const usedKeys = [...qml.matchAll(/strings\.t\("([^"]+)"\)/g)].map(m => m[1])
  for (const key of usedKeys) {
    assert.ok(Object.prototype.hasOwnProperty.call(en, key), `Missing i18n key: ${key}`)
  }

  // Verify every errorKey and statusTimeInfo key in StorageModel.js exists in i18n/en.json
  const modelKeys = [...modelSource.matchAll(/"(storage\.[A-Za-z0-9_]+)"/g)].map(m => m[1])
  for (const key of modelKeys) {
    assert.ok(Object.prototype.hasOwnProperty.call(en, key), `Missing model i18n key: ${key}`)
  }

  // Verify every raw Text { ... } block in Widget.qml sets textFormat: Text.PlainText
  const textBlocks = qml.match(/\bText\s*\{[\s\S]*?\}/g) || []
  assert.ok(textBlocks.length > 0)
  for (const block of textBlocks) {
    assert.ok(block.includes("textFormat: Text.PlainText"), `Raw Text block missing Text.PlainText:\n${block}`)
  }

  // Verify Widget.qml uses Omarchy theme tokens exclusively (no hardcoded hex colors)
  assert.equal(/#[0-9A-Fa-f]{3,8}\b/.test(qml), false, "Widget.qml must not hardcode hex colors")
})

console.log(`All ${passed} tests passed!`)

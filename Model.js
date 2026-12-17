// Pure helpers for the GPU and NPU widget, kept free of QML so they can be
// tested with node (tests/model.test.js).

// gpu_metrics v3.0 (AMD APUs with an NPU: Strix, Krackan, ...), from
// drivers/gpu/drm/amd/include/kgd_pp_interface.h. Offsets in bytes; the
// struct is 264 bytes, which the size check below relies on.
var V3 = {
  size: 264,
  temperatureGfx: 4,      // u16, centi-degrees C
  temperatureSoc: 6,      // u16, centi-degrees C
  gfxActivity: 42,        // u16, %
  vcnActivity: 44,        // u16, % (video encode/decode)
  ipuActivity: 46,        // u16[8], % per NPU column
  ipuReads: 98,           // u16, MB/s
  ipuWrites: 100,         // u16, MB/s
  socketPower: 112,       // u32, mW (whole chip)
  ipuPower: 116,          // u16, mW
  gfxPower: 124,          // u32, mW
  gfxClock: 174,          // u16, MHz
  ipuClock: 180           // u16, MHz
}

var U16_NA = 0xFFFF
var U32_NA = 0xFFFFFFFF

function u16(view, offset) {
  var v = view.getUint16(offset, true)
  return v === U16_NA ? -1 : v
}

function u32(view, offset) {
  var v = view.getUint32(offset, true)
  return v === U32_NA ? -1 : v
}

// Returns null for anything that isn't a whole v3.0 table, so the widget
// falls back to gpu_busy_percent instead of reading garbage.
function parseGpuMetrics(buffer) {
  if (!buffer || typeof buffer.byteLength !== "number" || buffer.byteLength < V3.size) return null
  var view = new DataView(buffer)
  var structureSize = view.getUint16(0, true)
  var formatRevision = view.getUint8(2)
  var contentRevision = view.getUint8(3)
  if (formatRevision !== 3 || contentRevision !== 0 || structureSize !== V3.size) return null

  var columns = []
  for (var i = 0; i < 8; i++) {
    var c = u16(view, V3.ipuActivity + 2 * i)
    if (c >= 0 && c <= 100) columns.push(c)
  }

  var tempGfx = u16(view, V3.temperatureGfx)
  var tempSoc = u16(view, V3.temperatureSoc)
  var gfx = u16(view, V3.gfxActivity)
  var vcn = u16(view, V3.vcnActivity)

  return {
    gpuPercent: gfx >= 0 && gfx <= 100 ? gfx : -1,
    videoPercent: vcn >= 0 && vcn <= 100 ? vcn : -1,
    gpuTempC: tempGfx > 0 ? tempGfx / 100 : -1,
    socTempC: tempSoc > 0 ? tempSoc / 100 : -1,
    gpuClockMhz: u16(view, V3.gfxClock),
    gpuPowerMw: u32(view, V3.gfxPower),
    chipPowerMw: u32(view, V3.socketPower),
    npuPercent: npuLoad(columns),
    npuPeakPercent: columns.length ? Math.max.apply(null, columns) : -1,
    npuClockMhz: u16(view, V3.ipuClock),
    npuPowerMw: u16(view, V3.ipuPower),
    npuReadMBs: u16(view, V3.ipuReads),
    npuWriteMBs: u16(view, V3.ipuWrites)
  }
}

// The NPU reports a busy % per column; its load is their mean.
function npuLoad(columns) {
  if (!columns || columns.length === 0) return -1
  var sum = 0
  for (var i = 0; i < columns.length; i++) sum += columns[i]
  return sum / columns.length
}

// discover.sh prints "key<TAB>path" lines. Only sysfs device folders and
// /dev/accel nodes are accepted, so a surprise in sysfs can't point the
// widget anywhere else.
function parseDiscovery(raw) {
  var out = { gpu: "", hwmon: "", npu: "", npuNode: "" }
  var lines = String(raw || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var parts = lines[i].split("\t")
    if (parts.length !== 2) continue
    var key = parts[0]
    var value = parts[1]
    if (key === "gpu" || key === "hwmon" || key === "npu") {
      if (safeSysPath(value)) out[key] = value
    } else if (key === "npunode") {
      if (/^\/dev\/accel\/accel[0-9]+$/.test(value)) out.npuNode = value
    }
  }
  return out
}

function safeSysPath(p) {
  return typeof p === "string" && p.length < 256 && p.indexOf("..") < 0 &&
    /^\/sys\/devices\/[A-Za-z0-9:._\/-]+$/.test(p)
}

// "client<TAB>pid<TAB>name" lines from npu-clients.sh.
function parseClients(raw) {
  var out = []
  var seen = {}
  var lines = String(raw || "").split("\n")
  for (var i = 0; i < lines.length && out.length < 8; i++) {
    var parts = lines[i].split("\t")
    if (parts.length !== 3 || parts[0] !== "client") continue
    var pid = parts[1]
    if (!/^[0-9]{1,8}$/.test(pid) || seen[pid]) continue
    seen[pid] = true
    out.push({ pid: pid, name: cleanName(parts[2]) })
  }
  return out
}

// Process names are whatever a program calls itself: keep them short and
// printable. They're also shown as plain text only.
function cleanName(name) {
  var s = String(name || "").replace(/[^\x20-\x7E]/g, "").trim()
  if (s.length > 32) s = s.slice(0, 32)
  return s !== "" ? s : "?"
}

function parseInteger(text) {
  var n = parseInt(String(text || "").trim(), 10)
  return isNaN(n) ? -1 : n
}

// runtime_status: "active", "suspended", "suspending", "resuming", "unsupported".
function npuAwake(status) {
  var s = String(status || "").trim()
  return s === "active" || s === "resuming"
}

function formatBytes(bytes, formatNumber) {
  if (bytes < 0) return "—"
  var mib = bytes / 1048576
  if (mib < 1024) return formatNumber(Math.round(mib), 0) + " MiB"
  return formatNumber(mib / 1024, 1) + " GiB"
}

function formatWatts(mW, formatNumber) {
  if (mW < 0) return "—"
  return formatNumber(mW / 1000, mW < 10000 ? 1 : 0) + " W"
}

function clampNumber(value, fallback, min, max) {
  var n = Number(value)
  if (isNaN(n)) n = fallback
  return Math.min(max, Math.max(min, n))
}

// Node test hook: QML ignores this, node picks the functions up.
if (typeof module !== "undefined") {
  module.exports = {
    V3: V3, parseGpuMetrics: parseGpuMetrics, npuLoad: npuLoad, parseDiscovery: parseDiscovery,
    safeSysPath: safeSysPath, parseClients: parseClients, cleanName: cleanName,
    parseInteger: parseInteger, npuAwake: npuAwake, formatBytes: formatBytes,
    formatWatts: formatWatts, clampNumber: clampNumber
  }
}

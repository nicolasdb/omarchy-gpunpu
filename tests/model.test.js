const assert = require("assert")
const fs = require("fs")
const path = require("path")

const Model = require(path.join(__dirname, "..", "Model.js"))
const fmt = (n, d) => Number(n).toFixed(d || 0)

function table(fill) {
  const buf = new ArrayBuffer(264)
  const v = new DataView(buf)
  v.setUint16(0, 264, true)
  v.setUint8(2, 3)
  v.setUint8(3, 0)
  fill(v)
  return buf
}

// 1. A v3.0 table decodes into the right units.
const m = Model.parseGpuMetrics(table(v => {
  v.setUint16(4, 3788, true)          // gfx 37.88 C
  v.setUint16(6, 3900, true)          // soc 39.00 C
  v.setUint16(42, 62, true)           // GPU 62%
  v.setUint16(44, 5, true)            // video 5%
  for (let i = 0; i < 8; i++) v.setUint16(46 + 2 * i, i < 4 ? 40 : 0, true)
  v.setUint16(98, 120, true)
  v.setUint16(100, 30, true)
  v.setUint32(112, 4396, true)        // chip 4.396 W
  v.setUint16(116, 850, true)         // NPU 0.85 W
  v.setUint32(124, 192, true)         // GPU 0.192 W
  v.setUint16(174, 924, true)
  v.setUint16(180, 1800, true)
}))
assert.strictEqual(m.gpuPercent, 62)
assert.strictEqual(m.videoPercent, 5)
assert.strictEqual(m.gpuTempC, 37.88)
assert.strictEqual(m.socTempC, 39)
assert.strictEqual(m.gpuClockMhz, 924)
assert.strictEqual(m.chipPowerMw, 4396)
assert.strictEqual(m.gpuPowerMw, 192)
assert.strictEqual(m.npuPercent, 20)
assert.strictEqual(m.npuPeakPercent, 40)
assert.strictEqual(m.npuClockMhz, 1800)
assert.strictEqual(m.npuPowerMw, 850)
assert.strictEqual(m.npuReadMBs, 120)
assert.strictEqual(m.npuWriteMBs, 30)

// 2. Anything but a whole v3.0 table is refused.
assert.strictEqual(Model.parseGpuMetrics(null), null)
assert.strictEqual(Model.parseGpuMetrics(new ArrayBuffer(100)), null)
assert.strictEqual(Model.parseGpuMetrics(table(v => v.setUint8(2, 2))), null)
assert.strictEqual(Model.parseGpuMetrics(table(v => v.setUint8(3, 1))), null)
assert.strictEqual(Model.parseGpuMetrics(table(v => v.setUint16(0, 200, true))), null)

// 3. "Not available" markers (all ones) come out as -1, not as huge numbers.
const na = Model.parseGpuMetrics(table(v => {
  v.setUint16(42, 0xFFFF, true)
  v.setUint32(112, 0xFFFFFFFF, true)
  for (let i = 0; i < 8; i++) v.setUint16(46 + 2 * i, 0xFFFF, true)
}))
assert.strictEqual(na.gpuPercent, -1)
assert.strictEqual(na.chipPowerMw, -1)
assert.strictEqual(na.npuPercent, -1)
assert.strictEqual(na.npuPeakPercent, -1)

// 4. Discovery only accepts sysfs device folders and accel nodes.
const d = Model.parseDiscovery([
  "gpu\t/sys/devices/pci0000:00/0000:00:08.1/0000:c1:00.0",
  "hwmon\t/sys/devices/pci0000:00/0000:00:08.1/0000:c1:00.0/hwmon/hwmon9",
  "npu\t/sys/devices/pci0000:00/0000:00:08.2/0000:c2:00.1",
  "npunode\t/dev/accel/accel0",
  "junk line"
].join("\n"))
assert.strictEqual(d.gpu, "/sys/devices/pci0000:00/0000:00:08.1/0000:c1:00.0")
assert.strictEqual(d.npuNode, "/dev/accel/accel0")
const bad = Model.parseDiscovery("gpu\t/home/x\nnpu\t/sys/devices/../../etc\nnpunode\t/dev/sda\nhwmon\t/sys/devices/a b")
assert.deepStrictEqual(bad, { gpu: "", hwmon: "", npu: "", npuNode: "" })

// 5. Client names are bounded, printable, and never markup-interpreted
// (the widget shows them as plain text; this keeps them short and clean).
const clients = Model.parseClients([
  "client\t1234\tflm",
  "client\t1234\tflm",
  "client\tabc\tbad-pid",
  "client\t99\t<img src=\"https://example.invalid/x\">",
  "client\t100\t\u0007bell\u001b[31m",
  "client\t101\t" + "x".repeat(80)
].join("\n"))
assert.strictEqual(clients.length, 4)
assert.deepStrictEqual(clients[0], { pid: "1234", name: "flm" })
assert.strictEqual(clients[1].name, "<img src=\"https://example.invali")
assert.strictEqual(clients[2].name, "bell[31m")
assert.strictEqual(clients[3].name.length, 32)
assert.strictEqual(Model.parseClients("client\t1\t\u0001").at(0).name, "?")

// 6. Formatting and state helpers.
assert.strictEqual(Model.formatBytes(468 * 1048576, fmt), "468 MiB")
assert.strictEqual(Model.formatBytes(2236 * 1048576, fmt), "2.2 GiB")
assert.strictEqual(Model.formatBytes(-1, fmt), "—")
assert.strictEqual(Model.formatWatts(4396, fmt), "4.4 W")
assert.strictEqual(Model.formatWatts(15500, fmt), "16 W")
assert.strictEqual(Model.npuAwake("active\n"), true)
assert.strictEqual(Model.npuAwake("suspended"), false)
assert.strictEqual(Model.parseInteger(" 62\n"), 62)
assert.strictEqual(Model.parseInteger(""), -1)
assert.strictEqual(Model.clampNumber("x", 1000, 250, 10000), 1000)
assert.strictEqual(Model.clampNumber(50, 1000, 250, 10000), 250)

// 7. This machine's real table, when there is one, decodes sensibly.
const real = "/sys/class/drm/card1/device/gpu_metrics"
if (fs.existsSync(real)) {
  const bytes = fs.readFileSync(real)
  const live = Model.parseGpuMetrics(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.length))
  if (live) {
    assert.ok(live.gpuPercent >= 0 && live.gpuPercent <= 100, "gpu % " + live.gpuPercent)
    assert.ok(live.gpuTempC > 10 && live.gpuTempC < 110, "gpu temp " + live.gpuTempC)
    assert.ok(live.chipPowerMw > 0 && live.chipPowerMw < 100000, "chip power " + live.chipPowerMw)
    console.log("live:", JSON.stringify(live))
  }
}

console.log("model tests passed")

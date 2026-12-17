import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// GPU load and NPU activity for AMD Ryzen AI machines. The bar reads one
// sysfs table (gpu_metrics) and one status file per tick; nothing is forked
// except a one-time discovery at start and, while the popup is open, the
// NPU client list.
BarWidget {
  id: root
  moduleName: "github.nicolasdb.gpunpu"

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  readonly property int sampleCount: Math.round(Model.clampNumber(setting("sampleCount", 12), 12, 6, 32))
  readonly property int sampleInterval: Math.round(Model.clampNumber(setting("sampleInterval", 1000), 1000, 500, 10000))
  readonly property bool showNpu: setting("showNpu", true) !== false

  readonly property int barWidth: 3
  readonly property int barGap: 1
  readonly property int barRadius: Style.cornerRadius > 0 ? 1 : 0
  readonly property int chartInnerWidth: sampleCount * barWidth + (sampleCount - 1) * barGap

  function scriptPath(name) {
    return decodeURIComponent(String(Qt.resolvedUrl(name)).replace(/^file:\/\//, ""))
  }

  // Where things are, from discover.sh.
  property string gpuDir: ""
  property string hwmonDir: ""
  property string npuDir: ""
  property string npuNode: ""
  property bool discovered: false

  // Live readings; -1 means unknown.
  property bool metricsOk: false
  property real gpuPercent: -1
  property real videoPercent: -1
  property real gpuTempC: -1
  property real socTempC: -1
  property real gpuClockMhz: -1
  property real gpuPowerMw: -1
  property real chipPowerMw: -1
  property real npuPercent: -1
  property real npuPeakPercent: -1
  property real npuClockMhz: -1
  property real npuPowerMw: -1
  property real npuReadMBs: -1
  property real npuWriteMBs: -1
  property bool npuIsAwake: false
  property var samples: []

  // Popup-only readings.
  property real vramUsed: -1
  property real vramTotal: -1
  property real gttUsed: -1
  property real gttTotal: -1
  property string npuFirmware: ""
  property var npuClients: []
  property bool clientsLoaded: false

  property bool popupOpen: false

  readonly property bool hasGpu: gpuDir !== ""
  readonly property bool hasNpu: npuDir !== ""
  readonly property bool npuBusy: npuIsAwake && npuPercent > 0

  readonly property color fg: bar ? bar.barForeground : Commons.Color.foreground
  readonly property color track: Util.alpha(fg, 0.14)
  readonly property color popupFg: Commons.Color.popups.text
  readonly property color popupMuted: Util.alpha(popupFg, 0.62)
  readonly property color popupTrack: Util.alpha(popupFg, 0.12)
  readonly property color npuIconColor: npuIsAwake ? fg : Util.alpha(fg, 0.38)

  function fmt(value, decimals) {
    return Commons.I18n.formatNumber(value, decimals || 0)
  }

  function pct(value) {
    return value >= 0 ? fmt(Math.round(value)) + "%" : "—"
  }

  function mhz(value) {
    return value > 0 ? fmt(value) + " MHz" : "—"
  }

  function celsius(value) {
    return value > 0 ? fmt(value, 1) + " °C" : "—"
  }

  readonly property string npuSummary: {
    if (!hasNpu) return strings.t("noNpu")
    if (!npuIsAwake) return strings.t("asleep")
    return npuPercent > 0 ? strings.t("awakeLoad").arg(fmt(Math.round(npuPercent))) : strings.t("awake")
  }

  readonly property string tooltipText: {
    if (popupOpen) return ""
    var lines = []
    lines.push(hasGpu ? strings.t("tooltipGpu").arg(gpuPercent >= 0 ? fmt(Math.round(gpuPercent)) : "…") : strings.t("noGpu"))
    if (hasNpu) {
      if (!npuIsAwake) lines.push(strings.t("tooltipNpuAsleep"))
      else if (npuPercent > 0) lines.push(strings.t("tooltipNpuLoad").arg(fmt(Math.round(npuPercent))))
      else lines.push(strings.t("tooltipNpuAwake"))
    }
    lines.push(strings.t("tooltipHint"))
    return lines.join("\n")
  }

  function initSamples() {
    var arr = []
    for (var i = 0; i < root.sampleCount; i++) arr.push(0)
    root.samples = arr
  }

  function pushSample(value) {
    var next = root.samples.slice()
    while (next.length < root.sampleCount) next.unshift(0)
    while (next.length > root.sampleCount) next.shift()
    next.shift()
    next.push(Util.clamp(value, 0, 1))
    root.samples = next
  }

  function barColorFor(fraction, recency) {
    return Util.alpha(root.fg, (fraction >= 0.5 ? 0.85 : 0.52) * recency)
  }

  function ingestDiscovery(raw) {
    var d = Model.parseDiscovery(raw)
    gpuDir = d.gpu
    hwmonDir = d.hwmon
    npuDir = d.npu
    npuNode = d.npuNode
    discovered = true
    refreshBar()
  }

  function ingestMetrics() {
    var m = Model.parseGpuMetrics(metricsFile.data())
    metricsOk = m !== null
    if (!m) {
      busyFile.reload()
      return
    }
    gpuPercent = m.gpuPercent
    videoPercent = m.videoPercent
    gpuTempC = m.gpuTempC
    socTempC = m.socTempC
    gpuClockMhz = m.gpuClockMhz
    gpuPowerMw = m.gpuPowerMw
    chipPowerMw = m.chipPowerMw
    npuPercent = m.npuPercent
    npuPeakPercent = m.npuPeakPercent
    npuClockMhz = m.npuClockMhz
    npuPowerMw = m.npuPowerMw
    npuReadMBs = m.npuReadMBs
    npuWriteMBs = m.npuWriteMBs
    if (gpuPercent >= 0) pushSample(gpuPercent / 100)
  }

  function refreshBar() {
    if (!discovered) return
    if (hasGpu) metricsFile.reload()
    if (hasNpu && showNpu) npuStatusFile.reload()
  }

  function refreshDetails() {
    if (!popupOpen || !discovered) return
    if (hasGpu) {
      vramUsedFile.reload()
      vramTotalFile.reload()
      gttUsedFile.reload()
      gttTotalFile.reload()
    }
    if (hasNpu) {
      npuStatusFile.reload()
      if (npuFirmware === "") npuFirmwareFile.reload()
      if (npuNode !== "" && !clientsProc.running) clientsProc.running = true
    }
  }

  function close() {
    popupOpen = false
  }

  onSampleCountChanged: {
    var next = root.samples.slice()
    while (next.length < root.sampleCount) next.unshift(0)
    while (next.length > root.sampleCount) next.shift()
    root.samples = next
  }

  onPopupOpenChanged: if (popupOpen) refreshDetails()

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Component.onCompleted: {
    initSamples()
    discoverProc.running = true
  }

  Timer {
    interval: root.sampleInterval
    running: root.discovered && (root.hasGpu || root.hasNpu)
    repeat: true
    onTriggered: root.refreshBar()
  }

  Timer {
    interval: 2000
    running: root.popupOpen
    repeat: true
    onTriggered: root.refreshDetails()
  }

  Process {
    id: discoverProc
    command: ["bash", root.scriptPath("discover.sh")]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.ingestDiscovery(text)
    }
  }

  Process {
    id: clientsProc
    command: ["bash", root.scriptPath("npu-clients.sh"), root.npuNode]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.npuClients = Model.parseClients(text)
        root.clientsLoaded = true
      }
    }
  }

  FileView {
    id: metricsFile
    path: root.hasGpu ? root.gpuDir + "/gpu_metrics" : ""
    printErrors: false
    onLoaded: root.ingestMetrics()
  }

  // Fallback for GPUs without a v3.0 metrics table.
  FileView {
    id: busyFile
    path: root.hasGpu ? root.gpuDir + "/gpu_busy_percent" : ""
    printErrors: false
    onLoaded: {
      var v = Model.parseInteger(text())
      root.gpuPercent = v
      if (v >= 0) root.pushSample(v / 100)
    }
  }

  FileView {
    id: npuStatusFile
    path: root.hasNpu ? root.npuDir + "/power/runtime_status" : ""
    printErrors: false
    onLoaded: root.npuIsAwake = Model.npuAwake(text())
  }

  FileView {
    id: npuFirmwareFile
    path: root.hasNpu ? root.npuDir + "/fw_version" : ""
    printErrors: false
    onLoaded: root.npuFirmware = Model.cleanName(text())
  }

  FileView {
    id: vramUsedFile
    path: root.hasGpu ? root.gpuDir + "/mem_info_vram_used" : ""
    printErrors: false
    onLoaded: root.vramUsed = Model.parseInteger(text())
  }

  FileView {
    id: vramTotalFile
    path: root.hasGpu ? root.gpuDir + "/mem_info_vram_total" : ""
    printErrors: false
    onLoaded: root.vramTotal = Model.parseInteger(text())
  }

  FileView {
    id: gttUsedFile
    path: root.hasGpu ? root.gpuDir + "/mem_info_gtt_used" : ""
    printErrors: false
    onLoaded: root.gttUsed = Model.parseInteger(text())
  }

  FileView {
    id: gttTotalFile
    path: root.hasGpu ? root.gpuDir + "/mem_info_gtt_total" : ""
    printErrors: false
    onLoaded: root.gttTotal = Model.parseInteger(text())
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: ""
    labelVisible: false
    hasVisualContent: true
    horizontalMargin: 7
    verticalPadding: 6
    fixedWidth: vertical ? -1 : content.implicitWidth + scaledHorizontalMargin * 2
    fixedHeight: vertical ? content.implicitHeight + scaledVerticalPadding * 2 : -1
    tooltipText: root.tooltipText
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton) root.popupOpen = !root.popupOpen
      else root.close()
    }

    Item {
      id: content
      anchors.centerIn: parent
      scale: button.pressScale
      implicitWidth: root.vertical ? verticalLayout.implicitWidth : layout.implicitWidth
      implicitHeight: root.vertical ? verticalLayout.implicitHeight : layout.implicitHeight

      readonly property int rowHeight: Math.max(Style.bar.iconCanvas, Style.font.body)

      component MeterIcon: Item {
        property string text: ""
        property color iconColor: root.fg
        implicitWidth: Style.bar.iconCanvas
        implicitHeight: Style.bar.iconCanvas
        width: implicitWidth
        height: implicitHeight

        OpticalGlyph {
          anchors.fill: parent
          text: parent.text
          fontFamily: button.fontFamily
          fontSize: Style.bar.iconFont
          color: parent.iconColor
          Behavior on color { ColorAnimation { duration: Style.duration(180) } }
        }
      }

      component PlainBarText: Text {
        textFormat: Text.PlainText
        color: root.fg
        font.family: button.fontFamily
        font.pixelSize: Style.font.body
        renderType: Text.NativeRendering
        height: content.rowHeight
        verticalAlignment: Text.AlignVCenter
      }

      Row {
        id: layout
        visible: !root.vertical
        height: content.rowHeight
        spacing: Style.space(8)
        anchors.centerIn: parent

        Row {
          visible: root.hasGpu || !root.discovered
          spacing: Style.space(4)
          height: content.rowHeight

          MeterIcon {
            text: "\u{F08AE}"
            anchors.verticalCenter: parent.verticalCenter
          }

          Item {
            width: root.chartInnerWidth + 2
            height: content.rowHeight - 2
            anchors.verticalCenter: parent.verticalCenter

            Rectangle {
              anchors.fill: parent
              radius: root.barRadius
              color: root.track
            }

            Row {
              anchors.fill: parent
              anchors.margins: 1
              spacing: root.barGap

              Repeater {
                model: root.sampleCount

                Item {
                  required property int index
                  readonly property real sampleValue: index < root.samples.length ? root.samples[index] : 0
                  readonly property real recency: 0.55 + 0.45 * ((index + 1) / Math.max(1, root.sampleCount))
                  width: root.barWidth
                  height: parent.height

                  Rectangle {
                    width: parent.width
                    height: Math.max(1, Math.round(parent.height * parent.sampleValue))
                    anchors.bottom: parent.bottom
                    radius: root.barRadius
                    color: root.barColorFor(parent.sampleValue, parent.recency)

                    Behavior on height {
                      NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
                    }
                  }
                }
              }
            }
          }
        }

        Row {
          visible: root.showNpu && root.hasNpu
          spacing: Style.space(3)
          height: content.rowHeight

          MeterIcon {
            text: "\u{F09D1}"
            iconColor: root.npuIconColor
            anchors.verticalCenter: parent.verticalCenter
          }

          PlainBarText {
            visible: root.npuBusy
            text: root.npuBusy ? root.fmt(Math.round(root.npuPercent)) + "%" : ""
            anchors.verticalCenter: parent.verticalCenter
          }
        }
      }

      Column {
        id: verticalLayout
        visible: root.vertical
        spacing: Style.space(4)
        anchors.centerIn: parent

        MeterIcon {
          visible: root.hasGpu
          text: "\u{F08AE}"
          anchors.horizontalCenter: parent.horizontalCenter
        }

        PlainBarText {
          visible: root.hasGpu
          text: root.gpuPercent >= 0 ? root.fmt(Math.round(root.gpuPercent)) : "…"
          font.pixelSize: Style.font.caption
          anchors.horizontalCenter: parent.horizontalCenter
        }

        MeterIcon {
          visible: root.showNpu && root.hasNpu
          text: "\u{F09D1}"
          iconColor: root.npuIconColor
          anchors.horizontalCenter: parent.horizontalCenter
        }
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(300))
    contentHeight: popup.fittedContentHeight(popupColumn.implicitHeight)

    component PopupText: Text {
      textFormat: Text.PlainText
      color: root.popupFg
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }

    component InfoRow: Item {
      property string label: ""
      property string value: ""
      width: parent ? parent.width : 0
      implicitHeight: Math.max(labelText.implicitHeight, valueText.implicitHeight)

      PopupText {
        id: labelText
        text: parent.label
        color: root.popupMuted
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
      }

      PopupText {
        id: valueText
        text: parent.value
        horizontalAlignment: Text.AlignRight
        anchors.right: parent.right
        anchors.left: labelText.right
        anchors.leftMargin: Style.space(12)
        elide: Text.ElideLeft
        anchors.verticalCenter: parent.verticalCenter
      }
    }

    component SectionTitle: Item {
      property string title: ""
      property string readout: ""
      width: parent ? parent.width : 0
      implicitHeight: Math.max(header.implicitHeight, readoutText.implicitHeight)

      PanelSectionHeader {
        id: header
        text: parent.title
        foreground: root.popupFg
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
      }

      PopupText {
        id: readoutText
        text: parent.readout
        font.bold: true
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
      }
    }

    component Meter: Rectangle {
      property real fraction: 0
      width: parent ? parent.width : 0
      height: Style.space(4)
      radius: Style.cornerRadius > 0 ? 2 : 0
      color: root.popupTrack

      Rectangle {
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: Math.max(parent.fraction > 0 ? 2 : 0, Math.round(parent.width * Util.clamp(parent.fraction, 0, 1)))
        radius: parent.radius
        color: Util.alpha(root.popupFg, 0.7)
        Behavior on width { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
      }
    }

    Column {
      id: popupColumn
      width: parent.width
      spacing: Style.space(12)

      Item {
        width: parent.width
        implicitHeight: Math.max(titleText.implicitHeight, metaText.implicitHeight)

        PopupText {
          id: titleText
          text: strings.t("title")
          font.pixelSize: Style.font.subtitle
          font.bold: true
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
        }

        PopupText {
          id: metaText
          text: {
            var bits = []
            if (root.chipPowerMw >= 0) bits.push(strings.t("chip").arg(Model.formatWatts(root.chipPowerMw, root.fmt)))
            if (root.socTempC > 0) bits.push(root.fmt(Math.round(root.socTempC)) + " °C")
            return bits.join(" · ")
          }
          color: root.popupMuted
          font.pixelSize: Style.font.caption
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
        }
      }

      // ---------- GPU ----------
      Column {
        visible: root.hasGpu
        width: parent.width
        spacing: Style.space(6)

        SectionTitle {
          title: strings.t("gpu")
          readout: root.pct(root.gpuPercent)
        }

        Meter { fraction: root.gpuPercent / 100 }

        InfoRow { label: strings.t("clock"); value: root.mhz(root.gpuClockMhz) }
        InfoRow { label: strings.t("temperature"); value: root.celsius(root.gpuTempC) }
        InfoRow { label: strings.t("power"); value: Model.formatWatts(root.gpuPowerMw, root.fmt) }
        InfoRow { label: strings.t("video"); value: root.pct(root.videoPercent) }
        InfoRow {
          label: strings.t("dedicatedMemory")
          value: strings.t("memoryPair").arg(Model.formatBytes(root.vramUsed, root.fmt)).arg(Model.formatBytes(root.vramTotal, root.fmt))
        }
        InfoRow {
          label: strings.t("sharedMemory")
          value: strings.t("memoryPair").arg(Model.formatBytes(root.gttUsed, root.fmt)).arg(Model.formatBytes(root.gttTotal, root.fmt))
        }
      }

      PanelSeparator {
        visible: root.hasGpu && root.hasNpu
        width: parent.width
      }

      // ---------- NPU ----------
      Column {
        visible: root.hasNpu
        width: parent.width
        spacing: Style.space(6)

        SectionTitle {
          title: strings.t("npu")
          readout: root.npuSummary
        }

        Meter {
          visible: root.npuIsAwake && root.metricsOk
          fraction: root.npuPercent / 100
        }

        InfoRow {
          visible: root.npuIsAwake && root.metricsOk
          label: strings.t("load")
          value: root.pct(root.npuPercent)
        }
        InfoRow {
          visible: root.npuIsAwake && root.metricsOk
          label: strings.t("clock")
          value: root.mhz(root.npuClockMhz)
        }
        InfoRow {
          visible: root.npuIsAwake && root.metricsOk
          label: strings.t("power")
          value: Model.formatWatts(root.npuPowerMw, root.fmt)
        }
        InfoRow {
          visible: root.npuIsAwake && root.metricsOk
          label: strings.t("bandwidth")
          value: strings.t("bandwidthPair")
            .arg(root.npuReadMBs >= 0 ? root.fmt(root.npuReadMBs) + " MB/s" : "—")
            .arg(root.npuWriteMBs >= 0 ? root.fmt(root.npuWriteMBs) + " MB/s" : "—")
        }
        InfoRow { label: strings.t("firmware"); value: root.npuFirmware !== "" ? root.npuFirmware : "—" }

        InfoRow {
          label: strings.t("usedBy")
          value: !root.clientsLoaded ? "…"
            : (root.npuClients.length === 0 ? strings.t("nobody") : "")
        }

        Repeater {
          model: root.npuClients

          InfoRow {
            required property var modelData
            label: "  " + modelData.name
            value: modelData.pid
          }
        }

        PopupText {
          text: strings.t("ownOnly")
          color: root.popupMuted
          font.pixelSize: Style.font.caption
          width: parent.width
          wrapMode: Text.WordWrap
        }
      }
    }
  }
}

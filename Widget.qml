import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "io.github.abaidullah9.storage"

  property bool popupOpen: false
  property var disks: []
  property bool ready: false
  property string errorText: ""
  property double lastScanMs: 0
  property double nowMs: Date.now()
  property bool refreshing: false

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property string fontFamily: bar ? bar.fontFamily : "JetBrainsMono Nerd Font"

  readonly property int intervalSec: {
    var value = root.settings ? Number(root.settings.refreshIntervalSec) : NaN
    if (!isFinite(value) || value < 15) return 60
    return Math.min(600, Math.round(value))
  }

  // One monochrome asset, tinted to the shell's foreground at draw time.
  // It therefore matches the bar on dark, light, or translucent backgrounds.
  readonly property url logoSource: Qt.resolvedUrl("assets/storage.svg")

  // The root filesystem is the one that matters for the bar label; the card
  // lists the rest. Falling back to the first real drive keeps this useful on
  // machines without a separate / mount.
  readonly property var primary: {
    var list = root.disks
    for (var i = 0; i < list.length; i++)
      if (list[i] && list[i].mount === "/") return list[i]
    return list.length > 0 ? list[0] : null
  }

  readonly property bool lowSpace: !!root.primary && Number(root.primary.percent) >= 90

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  function close() { popupOpen = false }

  function alpha(color, amount) {
    return Qt.rgba(color.r, color.g, color.b, amount)
  }

  function formatBytes(value) {
    var n = Number(value)
    if (!isFinite(n) || n < 0) return "–"
    var units = ["B", "K", "M", "G", "T", "P"]
    var i = 0
    while (n >= 1024 && i < units.length - 1) {
      n = n / 1024
      i++
    }
    var decimals = i === 0 || n >= 100 ? 0 : 1
    return Commons.I18n.formatNumber(n, decimals) + units[i]
  }

  function chipText() {
    var disk = root.primary
    if (!disk) return strings.t("storage.noData")
    return formatBytes(disk.avail) + " / " + formatBytes(disk.size)
  }

  // A vertical bar is only as wide as root.barSize, so it shows the free
  // space alone; the card and tooltip still carry the full numbers.
  function compactChipText() {
    var disk = root.primary
    if (!disk) return strings.t("storage.noData")
    return formatBytes(disk.avail)
  }

  function tooltipText() {
    var disk = root.primary
    if (!disk) return root.errorText || strings.t("storage.title")
    return strings.t("storage.tooltip")
      .arg(formatBytes(disk.avail))
      .arg(formatBytes(disk.size))
      .arg(String(disk.mount || "").substring(0, 40))
      .arg(Commons.I18n.formatNumber(Math.round(Number(disk.percent) || 0)))
  }

  function detailText(disk) {
    if (!disk) return ""
    return strings.t("storage.detail")
      .arg(formatBytes(disk.avail))
      .arg(formatBytes(disk.size))
      .arg(formatBytes(disk.used))
      .arg(Commons.I18n.formatNumber(Math.round(Number(disk.percent) || 0)))
  }

  function statusText() {
    if (root.errorText) return root.errorText
    if (!(root.lastScanMs > 0)) return ""
    var seconds = Math.max(0, Math.floor((root.nowMs - root.lastScanMs) / 1000))
    if (seconds < 5) return strings.t("storage.updatedJustNow")
    if (seconds < 60) return strings.t("storage.updatedSeconds")
      .arg(Commons.I18n.formatNumber(seconds))
    return strings.t("storage.updatedMinutes")
      .arg(Commons.I18n.formatNumber(Math.floor(seconds / 60)))
  }

  function shellQuote(value) {
    return "'" + String(value || "").replace(/'/g, "'\\''") + "'"
  }

  function refresh() {
    if (!dfProc.running) dfProc.running = true
  }

  function triggerRefresh() {
    refreshing = true
    root.refresh()
    refreshWatch.restart()
  }

  function openDrive() {
    var disk = root.primary
    if (!disk || !root.bar) return
    root.bar.run("xdg-open " + root.shellQuote(disk.mount))
    root.close()
  }

  function handleKey(event) {
    if (event.key === Qt.Key_R) {
      root.triggerRefresh()
      event.accepted = true
    } else if (event.key === Qt.Key_O) {
      root.openDrive()
      event.accepted = true
    } else if (event.key === Qt.Key_Escape) {
      root.close()
      event.accepted = true
    }
  }

  function fail(message) {
    root.refreshing = false
    root.errorText = String(message || "")
    root.ready = root.disks.length > 0
    root.lastScanMs = Date.now()
  }

  // Only aggregate numbers reach the widget. Text from the command is bounded,
  // split, and validated; every display sink uses Text.PlainText below.
  function applyDf(text) {
    var raw = String(text || "")
    if (raw.length > 65536) {
      fail(strings.t("storage.errorTooLarge"))
      return
    }

    var lines = raw.split("\n")
    var seen = {}
    var result = []
    for (var i = 1; i < lines.length && result.length < 12; i++) {
      var cols = lines[i].trim().split(/\s+/)
      if (cols.length < 6) continue

      var source = cols[0].substring(0, 80)
      var mount = cols.slice(5).join(" ").substring(0, 120)
      if (source.indexOf("/dev/") !== 0) continue
      if (mount === "/dev" || mount.indexOf("/dev/") === 0
          || mount.indexOf("/proc") === 0 || mount.indexOf("/sys") === 0
          || mount.indexOf("/run") === 0)
        continue

      var size = Number(cols[1])
      var used = Number(cols[2])
      var avail = Number(cols[3])
      var percent = Number(String(cols[4]).replace("%", ""))
      if (!isFinite(size) || size <= 0 || !isFinite(used) || used < 0
          || !isFinite(avail) || avail < 0)
        continue
      if (!isFinite(percent) || percent < 0 || percent > 100)
        percent = (used / size) * 100

      var entry = {
        source: source, size: size, used: used, avail: avail,
        percent: Math.max(0, Math.min(100, percent)), mount: mount
      }
      var existing = seen[source]
      if (existing === undefined) {
        seen[source] = result.length
        result.push(entry)
      } else if (mount === "/" && result[existing].mount !== "/") {
        result[existing] = entry
      }
    }

    result.sort(function(a, b) {
      if (a.mount === "/") return -1
      if (b.mount === "/") return 1
      return String(a.mount).localeCompare(String(b.mount))
    })

    if (result.length === 0) {
      fail(strings.t("storage.errorNoDisks"))
      return
    }

    root.disks = result
    root.ready = true
    root.refreshing = false
    root.errorText = ""
    root.lastScanMs = Date.now()
  }

  Process {
    id: dfProc
    running: false
    command: ["df", "-B1", "--output=source,size,used,avail,pcent,target"]

    // streamFinished carries no arguments: `text` is a property of the
    // collector. A function(text) handler would receive undefined.
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyDf(text)
    }

    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: if (text && text.trim() !== "") console.warn("storage", text.trim())
    }
  }

  Timer {
    id: refreshWatch
    interval: 5000
    repeat: false
    onTriggered: root.refreshing = false
  }

  Timer {
    id: startupScan
    interval: 500 + Math.floor(Math.random() * 1500)
    repeat: false
    running: true
    onTriggered: {
      root.refresh()
      scanTimer.start()
    }
  }

  Timer {
    id: scanTimer
    interval: root.intervalSec * 1000
    repeat: true
    running: false
    onTriggered: root.refresh()
  }

  Timer {
    id: cardClock
    interval: 15000
    running: root.popupOpen
    repeat: true
    onTriggered: root.nowMs = Date.now()
  }

  onPopupOpenChanged: {
    if (popupOpen) {
      root.nowMs = Date.now()
      if (Date.now() - root.lastScanMs > 15000) root.triggerRefresh()
      Qt.callLater(card.forceActiveFocus)
    }
  }

  IpcHandler {
    target: "io.github.abaidullah9.storage"
    function open(): string { root.popupOpen = true; return "ok" }
    function close(): string { root.close(); return "ok" }
    function toggle(): string { root.popupOpen = !root.popupOpen; return "ok" }
    function refresh(): string { root.triggerRefresh(); return "ok" }
  }

  component Logo: Item {
    id: logo
    property int logoSize: 13
    width: logo.logoSize
    height: logo.logoSize

    Image {
      id: logoSourceImage
      anchors.fill: parent
      source: root.logoSource
      sourceSize.width: logo.logoSize * 2
      sourceSize.height: logo.logoSize * 2
      fillMode: Image.PreserveAspectFit
      visible: false
      // Kept as a hidden layer so the mask effect can sample it as a texture.
      layer.enabled: true
    }

    // Paint the shell's foreground through the logo's alpha, the same way the
    // bar tints symbolic tray icons. That keeps it legible on any background.
    Rectangle {
      anchors.fill: parent
      color: root.lowSpace ? root.urgent : root.foreground
      layer.enabled: true
      layer.effect: MultiEffect {
        maskEnabled: true
        maskSource: logoSourceImage
        maskThresholdMin: 0.05
        maskSpreadAtMin: 1.0
      }
    }
  }

  component PlainText: Text {
    textFormat: Text.PlainText
    font.family: root.fontFamily
    color: Commons.Color.popups.text
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    keepSpace: true
    opacity: 1
    implicitWidth: root.vertical ? root.barSize : chipLoader.implicitWidth + Style.space(10)
    implicitHeight: root.vertical ? chipLoader.implicitHeight + Style.space(10) : root.barSize
    tooltipText: root.tooltipText()
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.triggerRefresh()
      else root.popupOpen = !root.popupOpen
    }

    Loader {
      id: chipLoader
      anchors.centerIn: parent
      sourceComponent: root.vertical ? verticalChip : horizontalChip
    }

    Component {
      id: horizontalChip
      Row {
        spacing: Style.space(4)
        scale: button.pressScale
        Behavior on scale {
          NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
        }

        Logo { logoSize: 13; anchors.verticalCenter: parent.verticalCenter }

        Text {
          textFormat: Text.PlainText
          text: root.chipText()
          color: root.lowSpace ? root.urgent : root.foreground
          font.family: root.fontFamily
          font.pixelSize: 11
          font.bold: true
          anchors.verticalCenter: parent.verticalCenter
        }
      }
    }

    Component {
      id: verticalChip
      Column {
        spacing: Style.space(2)
        scale: button.pressScale
        Behavior on scale {
          NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
        }

        Logo { logoSize: 13; anchors.horizontalCenter: parent.horizontalCenter }

        Text {
          textFormat: Text.PlainText
          text: root.compactChipText()
          color: root.lowSpace ? root.urgent : root.foreground
          font.family: root.fontFamily
          font.pixelSize: 10
          font.bold: true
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
    contentWidth: popup.fittedContentWidth(Style.space(340))
    contentHeight: popup.fittedContentHeight(card.implicitHeight, Style.space(440))

    Column {
      id: card
      width: parent.width
      spacing: Style.space(8)
      focus: true

      Keys.onPressed: function(event) { root.handleKey(event) }
      Component.onCompleted: if (root.popupOpen) Qt.callLater(card.forceActiveFocus)

      Row {
        width: parent.width
        spacing: Style.space(10)

        Logo { logoSize: 18; anchors.verticalCenter: parent.verticalCenter }

        Column {
          width: parent.width - 18 - Style.space(10) - refreshButton.implicitWidth - openButton.implicitWidth - Style.space(8) * 2
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(2)

          PlainText {
            width: parent.width
            text: strings.t("storage.title")
            font.pixelSize: Style.font.title
            font.bold: true
            elide: Text.ElideRight
          }

          PlainText {
            width: parent.width
            text: root.statusText()
            color: root.foreground
            opacity: 0.7
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }
        }

        Button {
          id: refreshButton
          text: root.refreshing ? strings.t("storage.refreshing") : "\u{F021}"
          foreground: root.foreground
          tooltipText: strings.t("storage.refreshTooltip")
          tooltipBackground: Commons.Color.popups.background
          tooltipForeground: root.foreground
          fontFamily: root.fontFamily
          fontSize: 10
          horizontalPadding: 8
          verticalPadding: 5
          active: root.refreshing
          onClicked: {
            root.triggerRefresh()
            card.forceActiveFocus()
          }
          anchors.verticalCenter: parent.verticalCenter
        }

        Button {
          id: openButton
          text: "\u{F07C}"
          foreground: root.foreground
          tooltipText: strings.t("storage.openDriveTooltip")
          tooltipBackground: Commons.Color.popups.background
          tooltipForeground: root.foreground
          fontFamily: root.fontFamily
          fontSize: 10
          horizontalPadding: 8
          verticalPadding: 5
          onClicked: {
            root.openDrive()
            card.forceActiveFocus()
          }
          anchors.verticalCenter: parent.verticalCenter
        }
      }

      Repeater {
        model: root.popupOpen ? root.disks : []
        delegate: Column {
          id: row
          required property var modelData
          width: parent.width
          spacing: Style.space(4)

          readonly property real percent: Math.max(0, Math.min(100, Number(row.modelData.percent) || 0))

          Row {
            width: parent.width
            spacing: Style.space(8)

            PlainText {
              id: mountLabel
              text: String(row.modelData.mount || "").substring(0, 40)
              font.pixelSize: Style.font.body
              font.bold: true
              elide: Text.ElideRight
              width: Math.min(parent.width * 0.6, implicitWidth)
            }

            PlainText {
              text: Commons.I18n.formatNumber(Math.round(row.percent)) + "%"
              color: row.percent >= 90 ? root.urgent : Commons.Color.popups.text
              font.pixelSize: Style.font.body
              font.bold: true
              horizontalAlignment: Text.AlignRight
              width: parent.width - mountLabel.width - Style.space(8)
            }
          }

          Rectangle {
            width: parent.width
            height: Math.max(4, Style.space(4))
            radius: Math.max(1, Style.cornerRadius / 3)
            color: root.alpha(root.foreground, 0.22)

            Rectangle {
              anchors.left: parent.left
              anchors.top: parent.top
              anchors.bottom: parent.bottom
              width: parent.width * (row.percent / 100)
              radius: Math.max(1, Style.cornerRadius / 3)
              color: row.percent >= 90 ? root.alpha(root.urgent, 0.85) : root.alpha(root.foreground, 0.55)
              Behavior on width {
                NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
              }
            }
          }

          PlainText {
            width: parent.width
            text: root.detailText(row.modelData)
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }
        }
      }

      PlainText {
        width: parent.width
        text: strings.t("storage.hint")
        color: Commons.Color.popups.text
        opacity: 0.6
        font.pixelSize: Style.font.caption
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignHCenter
      }
    }
  }
}

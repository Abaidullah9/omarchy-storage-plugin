import QtQuick
import QtQuick.Effects
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "StorageModel.js" as StorageModel

BarWidget {
  id: root
  moduleName: "io.github.abaidullah9.storage"

  property bool popupOpen: false
  property var disks: []
  property bool ready: false
  property string errorKey: ""
  property double lastScanMs: 0
  property double nowMs: Date.now()
  property bool refreshing: false
  property bool scanning: false
  property bool scanPending: false
  property bool scanReceivedOutput: false
  property bool scanTimedOut: false
  property string lastLoggedStderr: ""
  property bool autoScan: true

  readonly property var resolvedSettings: StorageModel.normalizeSettings(root.settings)
  readonly property int intervalSec: resolvedSettings.refreshIntervalSec
  readonly property int warningThreshold: resolvedSettings.warningThreshold
  readonly property string unitSystem: resolvedSettings.unitSystem
  readonly property string primaryMount: resolvedSettings.primaryMount
  readonly property string barScope: resolvedSettings.barScope

  // Every color comes from Omarchy's active theme roles (colors.toml + shell.toml):
  // bar ink tracks adaptive barForeground (opaque, glassy, transparent);
  // popup surfaces track Color.popups, Color.accent, Color.warning, Color.urgent, Color.muted.
  readonly property color barForeground: bar ? bar.barForeground : Commons.Color.bar.text
  readonly property color barUrgent: bar ? bar.urgent : Commons.Color.bar.active
  readonly property color popupForeground: Commons.Color.popups.text
  readonly property color popupMuted: Util.mix(Commons.Color.popups.text, Commons.Color.muted, 0.45)
  readonly property color popupAccent: Commons.Color.accent
  readonly property color popupWarning: Commons.Color.warning
  readonly property color popupUrgent: Commons.Color.urgent
  readonly property color meterTrack: Util.alpha(popupForeground, 0.18)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // Reactive error text so live language switches re-render errors too.
  readonly property string errorText: errorKey !== "" ? strings.t(errorKey) : ""

  // One pure-white SVG asset tinted via MultiEffect colorization at draw time,
  // preserving translucent deck depth and anti-aliased edges on every theme.
  readonly property url logoSource: Qt.resolvedUrl("assets/storage.svg")

  readonly property var primary: StorageModel.pickPrimaryDisk(root.disks, root.primaryMount)
  readonly property var summary: StorageModel.summarizeStorage(root.disks, root.primaryMount, root.barScope)
  readonly property bool lowSpace: StorageModel.isLowSpace(root.primary, root.warningThreshold)
    || (root.summary.valid && StorageModel.isLowSpace(root.summary, root.warningThreshold))

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  function close() { popupOpen = false }

  function severityColor(severity) {
    if (severity === "urgent") return root.popupUrgent
    if (severity === "warning") return root.popupWarning
    return root.popupAccent
  }

  function formatNumberLocalized(value, decimals) {
    return Commons.I18n.formatNumber(value, decimals)
  }

  function formatBytes(value) {
    return StorageModel.formatBytes(value, root.unitSystem, root.formatNumberLocalized)
  }

  function formatCompactBytes(value) {
    return StorageModel.formatCompactBytes(value, root.unitSystem, root.formatNumberLocalized)
  }

  function chipText() {
    if (!root.summary.valid) {
      if (root.errorKey === "" && (root.scanning || (!root.ready && root.lastScanMs === 0)))
        return "\u2026"
      return strings.t("storage.noData")
    }
    return root.formatBytes(root.summary.avail)
  }

  // A vertical bar is only as wide as root.barSize (28px by default), so it
  // uses compact single-letter units ("202G", "4.2G"); the card and tooltip
  // keep the full numbers.
  function compactChipText() {
    if (!root.summary.valid) {
      if (root.errorKey === "" && (root.scanning || (!root.ready && root.lastScanMs === 0)))
        return "\u2026"
      return "\u2013"
    }
    return root.formatCompactBytes(root.summary.avail)
  }

  function tooltipText() {
    if (!root.summary.valid) {
      return StorageModel.sanitizePlainText(root.errorText || strings.t("storage.title"), 120)
    }
    if (root.barScope === "total" && root.summary.driveCount > 1) {
      return StorageModel.sanitizePlainText(
        strings.t("storage.tooltipTotal")
          .arg(root.formatBytes(root.summary.avail))
          .arg(root.formatBytes(root.summary.size))
          .arg(Commons.I18n.formatNumber(root.summary.driveCount))
          .arg(Commons.I18n.formatNumber(Math.round(Number(root.summary.percent) || 0))),
        160
      )
    }
    const disk = root.primary
    if (!disk) {
      return StorageModel.sanitizePlainText(root.errorText || strings.t("storage.title"), 120)
    }
    const safeMount = StorageModel.sanitizePlainText(disk.mount, 48)
    return StorageModel.sanitizePlainText(
      strings.t("storage.tooltip")
        .arg(root.formatBytes(disk.avail))
        .arg(root.formatBytes(disk.size))
        .arg(safeMount)
        .arg(Commons.I18n.formatNumber(Math.round(Number(disk.percent) || 0))),
      160
    )
  }

  function detailText(disk) {
    if (!disk) return ""
    return strings.t("storage.detail")
      .arg(root.formatBytes(disk.avail))
      .arg(root.formatBytes(disk.size))
      .arg(root.formatBytes(disk.used))
  }

  function statusText() {
    if (root.errorText !== "" && root.disks.length > 0) return root.errorText
    if (root.scanning && root.disks.length === 0) return strings.t("storage.scanning")
    const info = StorageModel.statusTimeInfo(root.lastScanMs, root.nowMs)
    if (!info.key) return ""
    if (info.key === "storage.updatedJustNow") return strings.t(info.key)
    return strings.t(info.key).arg(Commons.I18n.formatNumber(info.value))
  }

  function refresh() {
    if (dfProc.running) {
      root.scanPending = true
      return
    }
    root.scanPending = false
    root.scanReceivedOutput = false
    root.scanTimedOut = false
    root.scanning = true
    dfTimeout.restart()
    dfProc.running = true
  }

  function triggerRefresh() {
    root.refreshing = true
    root.refresh()
    refreshWatch.restart()
  }

  function openMount(mountPath) {
    const target = String(mountPath || "")
    if (!StorageModel.isSafeMountPath(target)) return
    Util.execArgv(["xdg-open", target])
    root.close()
  }

  function openDrive() {
    const disk = root.primary
    if (!disk) return
    root.openMount(disk.mount)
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
    } else if (event.key === Qt.Key_Down || event.key === Qt.Key_J) {
      Util.clampContentY(driveFlick, driveFlick.contentY + Style.space(48))
      event.accepted = true
    } else if (event.key === Qt.Key_Up || event.key === Qt.Key_K) {
      Util.clampContentY(driveFlick, driveFlick.contentY - Style.space(48))
      event.accepted = true
    }
  }

  function fail(key) {
    root.refreshing = false
    root.errorKey = String(key || "storage.errorScanFailed")
    root.ready = root.disks.length > 0
    root.lastScanMs = Date.now()
    root.nowMs = root.lastScanMs
  }

  function handleDfStdout(text) {
    if (root.scanTimedOut) return
    root.scanReceivedOutput = true
    const parsed = StorageModel.parseDf(text)
    if (!parsed.ok) {
      root.fail(parsed.errorKey)
      return
    }
    root.disks = parsed.disks
    root.ready = true
    root.refreshing = false
    root.errorKey = ""
    root.lastLoggedStderr = ""
    root.lastScanMs = Date.now()
    root.nowMs = root.lastScanMs
  }

  function handleDfStderr(text) {
    const trimmed = String(text || "").trim()
    if (trimmed !== "" && trimmed !== root.lastLoggedStderr) {
      root.lastLoggedStderr = trimmed
      console.warn("storage", trimmed)
    }
  }

  Process {
    id: dfProc
    running: false
    command: ["df", "-l", "-B1", "--output=source,fstype,size,used,avail,pcent,target"]

    // streamFinished carries no arguments: `text` is a property of the
    // collector. A function(text) handler would receive undefined.
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.handleDfStdout(text)
    }

    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.handleDfStderr(text)
    }

    onExited: function(exitCode) {
      dfTimeout.stop()
      root.scanning = false
      root.refreshing = false
      if (!root.scanTimedOut && !root.scanReceivedOutput) {
        root.fail(exitCode !== 0 ? "storage.errorScanFailed" : "storage.errorNoDisks")
      }
      if (root.scanPending) {
        root.scanPending = false
        Qt.callLater(root.refresh)
      }
    }
  }

  // Kills a wedged `df` invocation so one hung filesystem never locks out future scans.
  Timer {
    id: dfTimeout
    interval: 8000
    repeat: false
    onTriggered: {
      if (dfProc.running) {
        root.scanTimedOut = true
        root.scanning = false
        dfProc.running = false
        root.fail("storage.errorTimeout")
      }
    }
  }

  Timer {
    id: refreshWatch
    interval: 8500
    repeat: false
    onTriggered: root.refreshing = false
  }

  Timer {
    id: startupScan
    interval: 80
    repeat: false
    running: true
    onTriggered: {
      if (!root.autoScan) return
      // Preserve synthetic data injected via `--set disks=...` in look previews.
      if (root.disks.length === 0 || root.lastScanMs > 0) {
        root.refresh()
      }
      scanTimer.start()
    }
  }

  Timer {
    id: scanTimer
    interval: root.intervalSec * 1000
    repeat: true
    running: false
    onTriggered: {
      if (root.bar && root.bar.sessionLocked) return
      root.refresh()
    }
  }

  Connections {
    target: root.bar
    ignoreUnknownSignals: true
    function onSessionLockedChanged() {
      if (root.bar && !root.bar.sessionLocked && root.autoScan) {
        if (Date.now() - root.lastScanMs >= root.intervalSec * 1000) {
          root.refresh()
        }
      }
    }
  }

  Timer {
    id: cardClock
    interval: 10000
    running: root.popupOpen
    repeat: true
    onTriggered: root.nowMs = Date.now()
  }

  onPopupOpenChanged: {
    if (popupOpen) {
      root.nowMs = Date.now()
      driveFlick.contentY = 0
      if (root.autoScan && (root.disks.length === 0 || Date.now() - root.lastScanMs > 15000)) {
        root.triggerRefresh()
      }
      Qt.callLater(card.forceActiveFocus)
    }
  }

  ShellIpc {
    target: "io.github.abaidullah9.storage"
    function open(): string {
      root.broadcast("close")
      root.popupOpen = true
      return "ok"
    }
    function close(): string {
      root.broadcast("close")
      return "ok"
    }
    function toggle(): string {
      if (root.popupOpen) {
        root.broadcast("close")
      } else {
        root.broadcast("close")
        root.popupOpen = true
      }
      return "ok"
    }
    function refresh(): string {
      root.broadcast("triggerRefresh")
      return "ok"
    }
  }

  component StorageLogo: Item {
    id: logo
    property real logoSize: 14
    property color tintColor: root.barForeground
    width: Math.round(logo.logoSize)
    height: Math.round(logo.logoSize)
    implicitWidth: width
    implicitHeight: height

    Image {
      anchors.fill: parent
      source: root.logoSource
      sourceSize.width: Math.max(16, Math.ceil(logo.width * Math.max(2, Screen.devicePixelRatio || 1)))
      sourceSize.height: Math.max(16, Math.ceil(logo.height * Math.max(2, Screen.devicePixelRatio || 1)))
      fillMode: Image.PreserveAspectFit
      smooth: true
      layer.enabled: true
      layer.effect: MultiEffect {
        colorization: 1.0
        colorizationColor: logo.tintColor
      }
    }
  }

  component PlainText: Text {
    textFormat: Text.PlainText
    font.family: root.fontFamily
    color: root.popupForeground
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    labelVisible: false
    hasVisualContent: true
    keepSpace: true
    implicitWidth: root.vertical ? root.barSize : chipLoader.implicitWidth + Style.space(14)
    implicitHeight: root.vertical ? Math.max(root.barSize, chipLoader.implicitHeight + Style.space(8)) : root.barSize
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

        StorageLogo {
          logoSize: Math.max(13, Math.round(Style.bar.iconSize * 1.12))
          tintColor: (root.lowSpace || (root.errorKey !== "" && !root.summary.valid)) ? root.barUrgent : root.barForeground
          anchors.verticalCenter: parent.verticalCenter
        }

        Text {
          textFormat: Text.PlainText
          text: root.chipText()
          color: (root.lowSpace || (root.errorKey !== "" && !root.summary.valid)) ? root.barUrgent : root.barForeground
          font.family: root.fontFamily
          font.pixelSize: Math.max(10, Math.round(Style.font.body * 0.88))
          font.bold: true
          renderType: Text.NativeRendering
          anchors.verticalCenter: parent.verticalCenter
        }
      }
    }

    Component {
      id: verticalChip
      Column {
        width: Math.max(16, root.barSize - Style.space(4))
        spacing: Style.space(2)
        scale: button.pressScale

        StorageLogo {
          logoSize: Math.max(13, Math.round(Style.bar.iconSize * 1.12))
          tintColor: (root.lowSpace || (root.errorKey !== "" && !root.summary.valid)) ? root.barUrgent : root.barForeground
          anchors.horizontalCenter: parent.horizontalCenter
        }

        Text {
          width: parent.width
          textFormat: Text.PlainText
          text: root.compactChipText()
          color: (root.lowSpace || (root.errorKey !== "" && !root.summary.valid)) ? root.barUrgent : root.barForeground
          font.family: root.fontFamily
          font.pixelSize: 9
          font.bold: true
          fontSizeMode: Text.HorizontalFit
          minimumPixelSize: 7
          horizontalAlignment: Text.AlignHCenter
          renderType: Text.NativeRendering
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
    contentWidth: popup.fittedContentWidth(Style.space(356))
    contentHeight: popup.fittedContentHeight(card.implicitHeight, Style.space(460))

    Column {
      id: card
      width: parent.width
      spacing: Style.space(10)
      focus: true

      Keys.onPressed: function(event) { root.handleKey(event) }
      Component.onCompleted: if (root.popupOpen) Qt.callLater(card.forceActiveFocus)

      Row {
        id: headerRow
        width: parent.width
        spacing: Style.space(10)

        StorageLogo {
          id: headerLogo
          logoSize: Math.max(20, Math.round(Style.font.title * 1.35))
          tintColor: (root.lowSpace || (root.errorKey !== "" && !root.primary))
            ? root.popupUrgent
            : root.popupAccent
          anchors.verticalCenter: parent.verticalCenter
        }

        Column {
          width: Math.max(0, headerRow.width - headerLogo.width - refreshButton.implicitWidth - openButton.implicitWidth - headerRow.spacing * 3)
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
            color: (root.errorKey !== "" && root.disks.length > 0) ? root.popupUrgent : root.popupMuted
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
            visible: text !== ""
          }
        }

        Button {
          id: refreshButton
          iconText: "\u{F0450}"
          iconSize: Style.font.body
          iconSpinning: root.refreshing
          foreground: root.popupForeground
          accent: root.popupAccent
          fontFamily: root.fontFamily
          horizontalPadding: Style.space(8)
          verticalPadding: Style.space(6)
          focusable: true
          active: root.refreshing
          tooltipText: strings.t("storage.refreshTooltip")
          onClicked: {
            root.triggerRefresh()
            card.forceActiveFocus()
          }
          anchors.verticalCenter: parent.verticalCenter
        }

        Button {
          id: openButton
          iconText: "\u{F0770}"
          iconSize: Style.font.body
          foreground: root.popupForeground
          accent: root.popupAccent
          fontFamily: root.fontFamily
          horizontalPadding: Style.space(8)
          verticalPadding: Style.space(6)
          focusable: true
          enabled: !!root.primary
          opacity: enabled ? 1.0 : 0.4
          tooltipText: strings.t("storage.openTooltip")
          onClicked: root.openDrive()
          anchors.verticalCenter: parent.verticalCenter
        }
      }

      PanelSeparator {
        width: parent.width
        foreground: root.popupForeground
      }

      BorderSurface {
        width: parent.width
        visible: root.disks.length === 0
        radius: Math.max(2, Style.cornerRadius)
        color: Style.normalFillFor(root.popupForeground, root.popupAccent)
        borderSpec: Border.controlSpec("normal", root.popupForeground, root.popupAccent)
        implicitHeight: emptyCol.implicitHeight + Style.space(20)

        Column {
          id: emptyCol
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.leftMargin: Style.space(12)
          anchors.rightMargin: Style.space(12)
          spacing: Style.space(8)

          PlainText {
            width: parent.width
            text: root.errorText !== "" ? root.errorText : strings.t("storage.scanning")
            color: root.errorText !== "" ? root.popupUrgent : root.popupMuted
            font.pixelSize: Style.font.body
            wrapMode: Text.WordWrap
          }

          Button {
            visible: root.errorText !== ""
            text: strings.t("storage.retry")
            iconText: "\u{F0450}"
            iconSize: Style.font.bodySmall
            foreground: root.popupForeground
            accent: root.popupAccent
            fontFamily: root.fontFamily
            bordered: true
            focusable: true
            onClicked: root.triggerRefresh()
          }
        }
      }

      Flickable {
        id: driveFlick
        width: parent.width
        visible: root.disks.length > 0
        height: Math.min(driveList.implicitHeight, Style.space(340))
        contentWidth: width
        contentHeight: driveList.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        WheelHandler {
          acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
          onWheel: function(event) {
            if (driveFlick.contentHeight > driveFlick.height) {
              Util.wheelScroll(driveFlick, event, Style.space(44))
            }
          }
        }

        Column {
          id: driveList
          width: driveFlick.width
          spacing: Style.space(8)

          Repeater {
            model: root.popupOpen ? root.disks : []
            delegate: BorderSurface {
              id: rowCard
              required property var modelData

              readonly property real percent: Math.max(0, Math.min(100, Number(rowCard.modelData.percent) || 0))
              readonly property string severity: StorageModel.usageSeverity(rowCard.modelData, root.warningThreshold)
              readonly property color meterColor: root.severityColor(rowCard.severity)
              readonly property string mountDisplay: StorageModel.sanitizePlainText(rowCard.modelData.mount, 48)
              readonly property string fsDisplay: StorageModel.sanitizePlainText(rowCard.modelData.fstype || "", 16)
              readonly property bool hovered: rowMouse.containsMouse

              width: driveList.width
              implicitHeight: rowInner.implicitHeight + Style.space(16)
              radius: Math.max(2, Style.cornerRadius)
              color: hovered
                ? Style.hoverFillFor(root.popupForeground, root.popupAccent)
                : Style.normalFillFor(root.popupForeground, root.popupAccent)
              borderSpec: hovered
                ? Border.controlSpec("hover-cursor", root.popupForeground, root.popupAccent)
                : Border.controlSpec("normal", root.popupForeground, root.popupAccent)

              Behavior on color {
                ColorAnimation { duration: Style.duration(120) }
              }

              Column {
                id: rowInner
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Style.space(10)
                anchors.rightMargin: Style.space(10)
                spacing: Style.space(6)

                Item {
                  id: rowHeader
                  width: parent.width
                  height: Math.max(mountLabel.implicitHeight, percentLabel.implicitHeight)

                  Row {
                    id: mountGroup
                    anchors.left: parent.left
                    anchors.right: percentLabel.left
                    anchors.rightMargin: Style.space(8)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(6)

                    PlainText {
                      id: mountLabel
                      text: rowCard.mountDisplay
                      color: rowCard.hovered ? root.popupAccent : root.popupForeground
                      font.pixelSize: Style.font.body
                      font.bold: true
                      elide: Text.ElideMiddle
                      width: Math.max(0, Math.min(
                        implicitWidth,
                        mountGroup.width - (fsBadge.visible ? fsBadge.implicitWidth + mountGroup.spacing : 0)
                      ))
                      anchors.verticalCenter: parent.verticalCenter
                    }

                    PlainText {
                      id: fsBadge
                      visible: rowCard.fsDisplay !== ""
                      text: rowCard.fsDisplay
                      color: root.popupMuted
                      font.pixelSize: Style.font.caption
                      anchors.verticalCenter: parent.verticalCenter
                    }
                  }

                  PlainText {
                    id: percentLabel
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: Commons.I18n.formatNumber(Math.round(rowCard.percent)) + "%"
                    color: rowCard.severity === "normal" ? root.popupForeground : rowCard.meterColor
                    font.pixelSize: Style.font.body
                    font.bold: true
                  }
                }

                Rectangle {
                  width: parent.width
                  height: Math.max(5, Style.space(5))
                  radius: Math.max(2, height / 2)
                  color: root.meterTrack

                  Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: Math.max(rowCard.percent > 0 ? parent.height : 0, parent.width * (rowCard.percent / 100))
                    radius: parent.radius
                    color: rowCard.meterColor
                    Behavior on width {
                      NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
                    }
                  }
                }

                Item {
                  width: parent.width
                  height: detailLabel.implicitHeight

                  PlainText {
                    id: detailLabel
                    anchors.left: parent.left
                    anchors.right: openCue.left
                    anchors.rightMargin: Style.space(6)
                    text: root.detailText(rowCard.modelData)
                    color: root.popupMuted
                    font.pixelSize: Style.font.caption
                    wrapMode: Text.WordWrap
                  }

                  PlainText {
                    id: openCue
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: "\u{F03CC}"
                    color: root.popupAccent
                    opacity: rowCard.hovered ? 0.9 : 0
                    font.pixelSize: Style.font.caption
                    Behavior on opacity {
                      NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
                    }
                  }
                }
              }

              MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openMount(rowCard.modelData.mount)
              }
            }
          }
        }
      }
    }
  }
}

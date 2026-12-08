import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "jarohull.runtime-guard"

  property int pct: 0
  property int usedMb: 0
  property int totalMb: 0
  property int availMb: 0
  property int deletedCount: 0
  property int deletedMb: 0
  property string topCulprit: ""
  property bool daemonOk: true
  property bool cleaning: false

  readonly property int warnThreshold: (root.settings && root.settings.warnThreshold !== undefined) ? Number(root.settings.warnThreshold) : 50
  readonly property int critThreshold: (root.settings && root.settings.critThreshold !== undefined) ? Number(root.settings.critThreshold) : 80
  readonly property int pollIntervalMs: Math.max(5, (root.settings && root.settings.pollIntervalSec !== undefined) ? Number(root.settings.pollIntervalSec) : 15) * 1000
  readonly property int minLeakMb: Math.max(1, (root.settings && root.settings.minLeakMb !== undefined) ? Number(root.settings.minLeakMb) : 20)

  readonly property string scriptPath: Qt.resolvedUrl("runtime-guard.sh").toString().replace(/^file:\/\//, "")

  readonly property color indicatorColor: {
    if (cleaning) return "#38bdf8"
    if (!daemonOk || pct >= critThreshold) return "#ef4444"
    if (pct >= warnThreshold) return "#eab308"
    return "#22c55e"
  }

  readonly property string statusTooltip: {
    var line = "/run/user tmpfs: " + pct + "% (" + usedMb + " / " + totalMb + " MB)"
    if (deletedCount > 0) {
      line += " • wyciek: " + deletedCount + " (" + deletedMb + " MB" + (topCulprit ? ", " + topCulprit : "") + ")"
    }
    if (!daemonOk) {
      line += " • app-daemon: PADŁ"
    }
    line += "\nKliknij: bezpieczne czyszczenie"
    return line
  }

  function parseOutput(raw) {
    var trimmed = (raw || "").trim()
    if (!trimmed) return
    try {
      var data = JSON.parse(trimmed)
      root.pct = data.pct || 0
      root.usedMb = data.used_mb || 0
      root.totalMb = data.total_mb || 0
      root.availMb = data.avail_mb || 0
      root.deletedCount = data.deleted_count || 0
      root.deletedMb = data.deleted_mb || 0
      root.topCulprit = data.top_culprit || ""
      root.daemonOk = data.daemon_ok !== false
    } catch (e) {}
  }

  function refresh() {
    if (statusProc.running || cleanProc.running) return
    statusProc.running = true
  }

  function cleanNow() {
    if (cleanProc.running) return
    root.cleaning = true
    cleanProc.running = true
  }

  implicitWidth: Math.max(Style.bar.statusSlot, 20)
  implicitHeight: Style.bar.statusSlot

  Process {
    id: statusProc
    command: ["bash", root.scriptPath, "status", String(root.minLeakMb)]
    stdout: StdioCollector {
      onStreamFinished: root.parseOutput(this.text)
    }
  }

  Process {
    id: cleanProc
    command: ["bash", root.scriptPath, "clean", String(root.minLeakMb)]
    stdout: StdioCollector {
      onStreamFinished: {
        root.parseOutput(this.text)
        root.cleaning = false
      }
    }
    onExited: root.cleaning = false
  }

  Timer {
    interval: root.pollIntervalMs
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    slotSize: Style.bar.statusSlot
    tooltipText: root.statusTooltip

    iconComponent: Component {
      Item {
        width: 12
        height: 12

        Rectangle {
          anchors.centerIn: parent
          width: 10
          height: 10
          radius: 2
          color: root.indicatorColor
          border.width: 1
          border.color: Qt.rgba(1, 1, 1, 0.3)

          Behavior on color {
            ColorAnimation { duration: 200 }
          }
        }
      }
    }

    onPressed: function(b) {
      if (b === Qt.MiddleButton) root.refresh()
      else if (b === Qt.LeftButton) root.cleanNow()
    }
  }
}

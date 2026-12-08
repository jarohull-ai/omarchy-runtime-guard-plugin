import QtQuick
import QtQuick.Layouts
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
  property var candidates: []
  property bool popupOpen: false
  property int pendingConfirmPid: -1

  readonly property int warnThreshold: (root.settings && root.settings.warnThreshold !== undefined) ? Number(root.settings.warnThreshold) : 50
  readonly property int critThreshold: (root.settings && root.settings.critThreshold !== undefined) ? Number(root.settings.critThreshold) : 80
  readonly property int pollIntervalMs: Math.max(5, (root.settings && root.settings.pollIntervalSec !== undefined) ? Number(root.settings.pollIntervalSec) : 15) * 1000
  readonly property int minLeakMb: Math.max(1, (root.settings && root.settings.minLeakMb !== undefined) ? Number(root.settings.minLeakMb) : 20)

  readonly property string scriptPath: Qt.resolvedUrl("runtime-guard.sh").toString().replace(/^file:\/\//, "")

  readonly property color indicatorColor: {
    if (!daemonOk || pct >= critThreshold) return "#ef4444"
    if (pct >= warnThreshold || deletedCount > 0) return "#eab308"
    return "#22c55e"
  }

  readonly property string statusTooltip: {
    var line = "/run/user tmpfs: " + pct + "% (" + usedMb + " / " + totalMb + " MB)"
    if (deletedCount > 0) {
      line += " • leak: " + deletedCount + " (" + deletedMb + " MB" + (topCulprit ? ", " + topCulprit : "") + ")"
    }
    if (!daemonOk) {
      line += " • app-daemon: FAILED"
    }
    line += "\nClick: inspect candidates (read-only)"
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
      root.candidates = Array.isArray(data.candidates) ? data.candidates : []
      root.pendingConfirmPid = -1
    } catch (e) {}
  }

  function refresh() {
    if (statusProc.running || actionProc.running) return
    statusProc.running = true
  }

  function terminateCandidate(pid, comm, startTicks) {
    if (actionProc.running) return
    actionProc.command = ["bash", root.scriptPath, "terminate", String(pid), String(comm), String(startTicks), String(root.minLeakMb)]
    actionProc.running = true
  }

  function restartDaemon() {
    if (actionProc.running) return
    actionProc.command = ["bash", root.scriptPath, "restart-daemon", String(root.minLeakMb)]
    actionProc.running = true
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
    id: actionProc
    command: ["bash", root.scriptPath, "status", String(root.minLeakMb)]
    stdout: StdioCollector {
      onStreamFinished: root.parseOutput(this.text)
    }
  }

  Timer {
    interval: root.pollIntervalMs
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  PopupWindow {
    id: popup
    visible: root.popupOpen
    anchor.item: button
    anchor.edges: Edges.Bottom
    anchor.gravity: Edges.Bottom
    implicitWidth: 320
    implicitHeight: contentCol.implicitHeight + 24
    color: "transparent"

    Rectangle {
      anchors.fill: parent
      radius: 10
      color: Qt.rgba(0.08, 0.10, 0.12, 0.94)
      border.width: 1
      border.color: Qt.rgba(1, 1, 1, 0.14)

      ColumnLayout {
        id: contentCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 12
        spacing: 8

        RowLayout {
          Layout.fillWidth: true
          spacing: 8

          Rectangle {
            width: 10
            height: 10
            radius: 2
            color: root.indicatorColor
          }

          Text {
            Layout.fillWidth: true
            text: "Runtime Guard (/run/user)"
            color: "#eef6fa"
            font.pixelSize: 12
            font.bold: true
            textFormat: Text.PlainText
          }

          Text {
            text: root.pct + "% (" + root.usedMb + "/" + root.totalMb + " MB)"
            color: "#9fb6c2"
            font.pixelSize: 11
            font.family: "monospace"
            textFormat: Text.PlainText
          }
        }

        Text {
          visible: root.candidates.length === 0
          Layout.fillWidth: true
          text: "No processes holding large (deleted) files."
          color: "#8aa1ad"
          font.pixelSize: 11
          textFormat: Text.PlainText
        }

        Repeater {
          model: root.candidates

          RowLayout {
            Layout.fillWidth: true
            spacing: 6
            required property var modelData

            Text {
              Layout.fillWidth: true
              text: modelData.comm + " (PID " + modelData.pid + ") · " + modelData.deleted_mb + " MB"
              color: modelData.protected ? "#8aa1ad" : "#f3f8fb"
              font.pixelSize: 11
              font.family: "monospace"
              elide: Text.ElideRight
              textFormat: Text.PlainText
            }

            Rectangle {
              visible: !modelData.protected
              implicitWidth: btnTxt.implicitWidth + 14
              implicitHeight: 22
              radius: 5
              color: root.pendingConfirmPid === modelData.pid ? "#dc2626" : Qt.rgba(1, 1, 1, 0.10)

              Text {
                id: btnTxt
                anchors.centerIn: parent
                text: root.pendingConfirmPid === modelData.pid ? "Confirm" : "Stop"
                color: "#ffffff"
                font.pixelSize: 10
                font.bold: true
                textFormat: Text.PlainText
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  if (root.pendingConfirmPid === modelData.pid) {
                    root.terminateCandidate(modelData.pid, modelData.comm, modelData.start_ticks)
                  } else {
                    root.pendingConfirmPid = modelData.pid
                  }
                }
              }
            }
          }
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: 8

          Rectangle {
            visible: !root.daemonOk
            implicitWidth: restartTxt.implicitWidth + 14
            implicitHeight: 24
            radius: 5
            color: "#b45309"

            Text {
              id: restartTxt
              anchors.centerIn: parent
              text: "Restart app-daemon"
              color: "#ffffff"
              font.pixelSize: 11
              textFormat: Text.PlainText
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.restartDaemon()
            }
          }

          Item { Layout.fillWidth: true }

          Rectangle {
            implicitWidth: refreshTxt.implicitWidth + 14
            implicitHeight: 24
            radius: 5
            color: Qt.rgba(1, 1, 1, 0.08)

            Text {
              id: refreshTxt
              anchors.centerIn: parent
              text: "Refresh"
              color: "#d7e6ee"
              font.pixelSize: 11
              textFormat: Text.PlainText
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                root.pendingConfirmPid = -1
                root.refresh()
              }
            }
          }

          Rectangle {
            implicitWidth: closeTxt.implicitWidth + 14
            implicitHeight: 24
            radius: 5
            color: Qt.rgba(1, 1, 1, 0.08)

            Text {
              id: closeTxt
              anchors.centerIn: parent
              text: "Close"
              color: "#d7e6ee"
              font.pixelSize: 11
              textFormat: Text.PlainText
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                root.pendingConfirmPid = -1
                root.popupOpen = false
              }
            }
          }
        }
      }
    }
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
      else if (b === Qt.LeftButton) {
        root.pendingConfirmPid = -1
        root.popupOpen = !root.popupOpen
        if (root.popupOpen) root.refresh()
      }
    }
  }
}

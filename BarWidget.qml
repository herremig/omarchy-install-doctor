import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Bar icon for omarchy-install-doctor. Runs the doctor offline (local pacman
// databases only, no AUR lookups) on start and every refreshIntervalMin
// minutes, and shows the result. Click opens the full report in a terminal,
// right-click runs it with --fix, which asks before every change.
BarWidget {
  id: root
  moduleName: "herremig.install-doctor"

  readonly property string doctor: Qt.resolvedUrl("bin/omarchy-install-doctor").toString().replace(/^file:\/\//, "")
  readonly property int refreshMinutes: Math.max(15, Number(settings.refreshIntervalMin) || 360)
  readonly property bool hideWhenHealthy: settings.hideWhenHealthy === true

  property bool checking: false
  property bool failed: false
  property int errors: 0
  property int warnings: 0
  property string _stdout: ""

  readonly property bool healthy: !failed && errors === 0 && warnings === 0

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function refresh() {
    if (checkProc.running) return
    root.checking = true
    checkProc.running = true
  }

  function openReport(fix) {
    if (!root.bar) return
    // The script path is the plugin's own and contains no user input.
    root.bar.run("omarchy-launch-floating-terminal-with-presentation '" + root.doctor + (fix ? " --fix" : "") + "'")
  }

  function parse(text) {
    try {
      var data = JSON.parse(String(text).slice(0, 1048576))
      var e = Number(data.errors), w = Number(data.warnings)
      root.errors = isFinite(e) && e >= 0 ? Math.min(Math.floor(e), 999) : 0
      root.warnings = isFinite(w) && w >= 0 ? Math.min(Math.floor(w), 999) : 0
      root.failed = false
    } catch (err) {
      root.failed = true
    }
  }

  visible: !(hideWhenHealthy && healthy && !checking)
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  ShellIpc {
    target: "herremig.install-doctor"

    function refresh(): void {
      root.broadcast("refresh")
    }
  }

  Process {
    id: checkProc
    command: [root.doctor, "--json", "--offline"]
    stdout: StdioCollector { id: checkStdout; waitForEnd: true; onStreamFinished: root._stdout = text }
    onExited: function(exitCode) {
      root.checking = false
      if (exitCode === 0) root.parse(checkStdout.text || root._stdout)
      else root.failed = true
    }
  }

  Timer {
    interval: root.refreshMinutes * 60000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: String.fromCodePoint(0xF04D9) // nf-md-stethoscope
    slotSize: Style.bar.statusSlot
    active: root.errors > 0 || root.failed
    dimmed: root.healthy
    tooltipText: {
      var head
      var errorsText = strings.tn("count.errors", root.errors).arg(Commons.I18n.formatNumber(root.errors))
      var warningsText = strings.tn("count.warnings", root.warnings).arg(Commons.I18n.formatNumber(root.warnings))
      if (root.checking && root.errors + root.warnings === 0) head = strings.t("tooltip.checking")
      else if (root.failed) head = strings.t("tooltip.failed")
      else if (root.errors > 0 && root.warnings > 0) head = strings.t("tooltip.summaryBoth").arg(errorsText).arg(warningsText)
      else if (root.errors > 0) head = strings.t("tooltip.summary").arg(errorsText)
      else if (root.warnings > 0) head = strings.t("tooltip.summary").arg(warningsText)
      else head = strings.t("tooltip.healthy")
      return head + "\n" + strings.t("tooltip.actions")
    }
    onPressed: function(mouseButton) {
      root.openReport(mouseButton === Qt.RightButton)
    }
  }
}

import QtQuick
import QtQuick.Controls as QQC
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Bar icon and panel for omarchy-install-doctor.
//
// The doctor runs offline (local pacman databases only, no network) at startup,
// every refreshIntervalMin minutes, when the panel opens, and when --fix asks
// over IPC. Left click opens the panel: findings grouped by severity, each
// expandable, fixable ones with a checkbox. "Fix selected" opens a terminal
// running `--fix-ids`, which shows every command and asks before running it, so
// sudo can prompt for the password there. Right click opens the full report.
Panel {
  id: root
  moduleName: "herremig.install-doctor"
  ipcTarget: "herremig.install-doctor"
  manageIpc: false

  readonly property string doctor: Qt.resolvedUrl("bin/omarchy-install-doctor").toString().replace(/^file:\/\//, "")
  readonly property int refreshMinutes: Math.max(15, Number(setting("refreshIntervalMin", 360)) || 360)
  readonly property bool hideWhenHealthy: setting("hideWhenHealthy", false) === true

  property bool checking: false
  property bool failed: false
  property int errors: 0
  property int warnings: 0
  property int infos: 0
  property string checkedAt: ""
  property var findings: []
  property var selected: ({})   // id -> bool
  property var expanded: ({})   // id -> bool
  property string _stdout: ""

  readonly property bool healthy: !failed && errors === 0 && warnings === 0
  readonly property var fixable: findings.filter(function(f) { return f.fixable })
  readonly property var selectedIds: fixable.filter(function(f) { return root.selected[f.id] === true }).map(function(f) { return f.id })

  readonly property color fg: root.bar ? root.bar.foreground : Commons.Color.foreground
  readonly property color muted: Qt.darker(fg, 1.4)
  readonly property color errorColor: Commons.Color.urgent
  property color warningColor: "#e5c07b"
  readonly property color infoColor: Commons.Color.accent
  readonly property color okColor: "#9ece6a"
  readonly property string fontFamily: root.bar ? root.bar.fontFamily : Style.font.family

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // ---------------------------------------------------------------- data

  function refresh() {
    if (checkProc.running) return
    root.checking = true
    checkProc.running = true
  }

  function clip(value, max) {
    return String(value === undefined || value === null ? "" : value).slice(0, max)
  }

  function clipList(list, maxItems, maxLength) {
    if (!Array.isArray(list)) return []
    return list.slice(0, maxItems).map(function(s) { return root.clip(s, maxLength) })
  }

  // The doctor's JSON is local, but it carries package names, file names and
  // menu labels, so bound everything before it reaches the UI.
  function parse(text) {
    var data
    try {
      data = JSON.parse(String(text).slice(0, 1048576))
    } catch (err) {
      root.failed = true
      return
    }
    var count = function(v) { var n = Number(v); return isFinite(n) && n >= 0 ? Math.min(Math.floor(n), 999) : 0 }
    var list = Array.isArray(data.findings) ? data.findings.slice(0, 100) : []
    var clean = []
    for (var i = 0; i < list.length; i++) {
      var f = list[i] || {}
      var id = root.clip(f.id, 200)
      if (!/^[A-Za-z0-9._+@:-]+$/.test(id)) continue
      if (["error", "warning", "info"].indexOf(f.severity) < 0) continue
      clean.push({
        id: id,
        severity: f.severity,
        label: root.clip(f.label || f.title, 120),
        summary: root.clip(f.summary, 200),
        detail: root.clipList(f.detail, 40, 300),
        fix: root.clipList(f.fix, 12, 300),
        hint: root.clipList(f.hint, 4, 200),
        fixable: f.fixable === true && Array.isArray(f.fix) && f.fix.length > 0
      })
    }

    // Keep earlier choices; anything newly fixable starts ticked.
    var nextSelected = {}
    for (var j = 0; j < clean.length; j++) {
      if (!clean[j].fixable) continue
      var prev = root.selected[clean[j].id]
      nextSelected[clean[j].id] = prev === undefined ? true : prev
    }

    root.errors = count(data.errors)
    root.warnings = count(data.warnings)
    root.infos = count(data.info)
    root.checkedAt = root.clip(data.checkedAt, 40)
    root.selected = nextSelected
    root.findings = clean
    root.failed = false
  }

  function ofSeverity(severity) {
    return root.findings.filter(function(f) { return f.severity === severity })
  }

  function toggleSelected(id) {
    var next = Object.assign({}, root.selected)
    next[id] = !(next[id] === true)
    root.selected = next
  }

  function toggleExpanded(id) {
    var next = Object.assign({}, root.expanded)
    next[id] = !(next[id] === true)
    root.expanded = next
  }

  function severityColor(severity) {
    if (severity === "error") return root.errorColor
    if (severity === "warning") return root.warningColor
    return root.infoColor
  }

  function severityGlyph(severity) {
    if (severity === "error") return "✗"
    if (severity === "warning") return "!"
    return "•"
  }

  // ---------------------------------------------------------------- actions

  function runInTerminal(args) {
    if (!root.bar) return
    // Only the plugin's own script path and validated finding ids reach the shell.
    root.bar.run("omarchy-launch-floating-terminal-with-presentation '" + root.doctor + (args ? " " + args : "") + "'")
  }

  function openReport() {
    root.close()
    root.runInTerminal("")
  }

  function fixSelected() {
    var ids = root.selectedIds.filter(function(id) { return /^[A-Za-z0-9._+@:-]+$/.test(id) })
    if (ids.length === 0) return
    root.close()
    root.runInTerminal("--fix-ids " + ids.join(","))
  }

  // Warnings use the theme's yellow (color3) when it has one.
  function readWarningColor(text) {
    var match = /^\s*color3\s*=\s*["']?(#[0-9a-fA-F]{6})["']?/m.exec(String(text))
    if (match) root.warningColor = match[1]
  }

  property FileView themeColors: FileView {
    path: Commons.Color.currentThemePath + "/colors.toml"
    watchChanges: false
    printErrors: false
    onLoaded: root.readWarningColor(text())
  }

  ShellIpc {
    target: "herremig.install-doctor"

    function open(): void { root.open() }
    function close(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): void { root.refresh() }
  }

  onOpenedChanged: {
    if (opened) {
      themeColors.reload()
      refresh()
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

  visible: !(hideWhenHealthy && healthy && !checking && !opened)
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // ---------------------------------------------------------------- bar icon

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: String.fromCodePoint(0xF04D9) // nf-md-stethoscope
    slotSize: Style.bar.statusSlot
    active: root.errors > 0 || root.failed
    dimmed: root.healthy && !root.opened
    tooltipText: root.opened ? "" : root.statusLine() + "\n" + strings.t("tooltip.actions")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.openReport()
      else root.toggle()
    }
  }

  function countText(key, n) {
    return strings.tn(key, n).arg(Commons.I18n.formatNumber(n))
  }

  function statusLine() {
    if (root.checking && root.findings.length === 0) return strings.t("status.checking")
    if (root.failed) return strings.t("status.failed")
    if (root.errors > 0 && root.warnings > 0)
      return strings.t("status.both").arg(countText("count.errors", root.errors)).arg(countText("count.warnings", root.warnings))
    if (root.errors > 0) return strings.t("status.one").arg(countText("count.errors", root.errors))
    if (root.warnings > 0) return strings.t("status.one").arg(countText("count.warnings", root.warnings))
    return strings.t("status.healthy")
  }

  function checkedAtText() {
    if (root.checking) return strings.t("meta.checking")
    var when = new Date(root.checkedAt)
    if (isNaN(when.getTime())) return ""
    return strings.t("meta.checkedAt").arg(when.toLocaleTimeString(Qt.locale(Commons.I18n.formatLocale), Locale.ShortFormat))
  }

  // ---------------------------------------------------------------- panel

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(460))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      anchors.fill: parent
      implicitHeight: column.implicitHeight
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onActivateRequested: root.fixSelected()

      Column {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(12)

        // ---- Hero: icon · title + status · re-check
        Item {
          width: parent.width
          implicitHeight: Math.max(heroIcon.implicitHeight, heroText.implicitHeight)

          PlainText {
            id: heroIcon
            text: String.fromCodePoint(0xF04D9)
            color: root.failed || root.errors > 0 ? root.errorColor
                 : root.warnings > 0 ? root.warningColor
                 : root.okColor
            font.pixelSize: Style.font.display
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            Behavior on color { ColorAnimation { duration: Style.duration(200) } }
          }

          Column {
            id: heroText
            anchors.left: heroIcon.right
            anchors.leftMargin: Style.space(12)
            anchors.right: recheck.left
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)

            PlainText {
              width: parent.width
              text: strings.t("panel.title")
              font.pixelSize: Style.font.title
              font.bold: true
              elide: Text.ElideRight
            }

            PlainText {
              width: parent.width
              text: root.statusLine() + (root.checkedAtText() ? "  ·  " + root.checkedAtText() : "")
              color: root.muted
              font.pixelSize: Style.font.caption
              elide: Text.ElideRight
            }
          }

          PanelActionButton {
            id: recheck
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            iconText: String.fromCodePoint(0xF0450) // nf-md-refresh
            tooltipText: strings.t("action.recheck")
            foreground: root.fg
            fontFamily: root.fontFamily
            enabled: !root.checking
            opacity: root.checking ? 0.5 : 1
            onClicked: root.refresh()
          }
        }

        // ---- Count badges
        Row {
          spacing: Style.space(8)
          Badge { glyph: "✗"; count: root.errors; tint: root.errorColor; label: countText("count.errors", root.errors) }
          Badge { glyph: "!"; count: root.warnings; tint: root.warningColor; label: countText("count.warnings", root.warnings) }
          Badge { glyph: "•"; count: root.infos; tint: root.infoColor; label: strings.t("count.info").arg(Commons.I18n.formatNumber(root.infos)) }
        }

        PanelSeparator { width: parent.width; foreground: root.fg }

        // ---- All good
        Column {
          visible: root.healthy && !root.checking
          width: parent.width
          spacing: Style.space(4)

          PlainText {
            width: parent.width
            text: "✓  " + strings.t("healthy.title")
            color: root.okColor
            font.pixelSize: Style.font.subtitle
            font.bold: true
          }
          PlainText {
            width: parent.width
            text: strings.t("healthy.body")
            color: root.muted
            font.pixelSize: Style.font.caption
            wrapMode: Text.Wrap
          }
        }

        // ---- Findings
        Flickable {
          id: list
          width: parent.width
          height: Math.min(listColumn.implicitHeight, Style.space(420))
          visible: root.findings.length > 0
          contentHeight: listColumn.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick
          QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }

          Column {
            id: listColumn
            width: list.width - (list.contentHeight > list.height ? Style.space(10) : 0)
            spacing: Style.space(6)

            Repeater {
              model: [
                { severity: "error", key: "section.errors" },
                { severity: "warning", key: "section.warnings" },
                { severity: "info", key: "section.info" }
              ]

              Column {
                id: group
                required property var modelData
                readonly property var items: root.ofSeverity(modelData.severity)
                visible: items.length > 0
                width: listColumn.width
                spacing: Style.space(4)

                PanelSectionHeader {
                  text: strings.t(group.modelData.key).toUpperCase()
                  foreground: root.fg
                  fontFamily: root.fontFamily
                  topPadding: Style.space(4)
                }

                Repeater {
                  model: group.items
                  FindingRow {
                    required property var modelData
                    finding: modelData
                    width: group.width
                  }
                }
              }
            }
          }
        }

        PanelSeparator { width: parent.width; foreground: root.fg }

        // ---- Footer
        Item {
          width: parent.width
          implicitHeight: Math.max(reportButton.implicitHeight, fixButton.implicitHeight)

          Button {
            id: reportButton
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: strings.t("action.report")
            iconText: String.fromCodePoint(0xF09A8) // nf-md-console
            foreground: root.fg
            fontFamily: root.fontFamily
            bordered: true
            onClicked: root.openReport()
          }

          Button {
            id: fixButton
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            visible: root.fixable.length > 0
            enabled: root.selectedIds.length > 0
            opacity: enabled ? 1 : 0.5
            text: strings.tn("action.fixSelected", root.selectedIds.length).arg(Commons.I18n.formatNumber(root.selectedIds.length))
            iconText: String.fromCodePoint(0xF0AD) // nf-fa-wrench
            foreground: root.fg
            accent: Commons.Color.accent
            fontFamily: root.fontFamily
            bordered: true
            active: enabled
            onClicked: root.fixSelected()
          }
        }

        PlainText {
          visible: root.fixable.length > 0
          width: parent.width
          text: strings.t("footer.fixNote")
          color: root.muted
          font.pixelSize: Style.font.caption
          wrapMode: Text.Wrap
        }
      }
    }
  }

  // ---------------------------------------------------------------- components

  component PlainText: Text {
    textFormat: Text.PlainText
    color: root.fg
    font.family: root.fontFamily
    font.pixelSize: Style.font.body
  }

  component Badge: Rectangle {
    id: badge
    property string glyph: ""
    property int count: 0
    property color tint: root.fg
    property string label: ""
    implicitWidth: badgeText.implicitWidth + Style.space(16)
    implicitHeight: badgeText.implicitHeight + Style.space(6)
    radius: Style.cornerRadius > 0 ? height / 2 : 0
    color: Qt.rgba(tint.r, tint.g, tint.b, count > 0 ? 0.16 : 0.06)
    border.width: 1
    border.color: Qt.rgba(tint.r, tint.g, tint.b, count > 0 ? 0.6 : 0.2)

    PlainText {
      id: badgeText
      anchors.centerIn: parent
      text: badge.glyph + " " + badge.label
      color: badge.count > 0 ? badge.tint : root.muted
      font.pixelSize: Style.font.caption
      font.bold: badge.count > 0
    }
  }

  component TickBox: Rectangle {
    id: box
    property bool checked: false
    signal toggled()
    implicitWidth: Style.space(16)
    implicitHeight: Style.space(16)
    radius: Style.cornerRadius > 0 ? Style.space(3) : 0
    color: checked ? Commons.Color.accent : "transparent"
    border.width: 1
    border.color: checked ? Commons.Color.accent : root.muted

    PlainText {
      anchors.centerIn: parent
      visible: box.checked
      text: "✓"
      color: Commons.Color.background
      font.pixelSize: Style.font.caption
      font.bold: true
    }

    MouseArea {
      anchors.fill: parent
      anchors.margins: -Style.space(4)
      cursorShape: Qt.PointingHandCursor
      onClicked: box.toggled()
    }
  }

  component FindingRow: Rectangle {
    id: row
    property var finding: ({})
    readonly property bool isOpen: root.expanded[finding.id] === true
    readonly property color tint: root.severityColor(finding.severity)

    implicitHeight: rowColumn.implicitHeight + Style.space(12)
    radius: Style.cornerRadius > 0 ? Style.space(6) : 0
    color: rowMouse.containsMouse || isOpen ? Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.06) : "transparent"
    border.width: 1
    border.color: Qt.rgba(tint.r, tint.g, tint.b, isOpen ? 0.5 : 0.22)

    // Severity stripe
    Rectangle {
      anchors.left: parent.left
      anchors.top: parent.top
      anchors.bottom: parent.bottom
      anchors.margins: 1
      width: Style.space(3)
      radius: row.radius
      color: row.tint
    }

    MouseArea {
      id: rowMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: root.toggleExpanded(row.finding.id)
    }

    Column {
      id: rowColumn
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.leftMargin: Style.space(12)
      anchors.rightMargin: Style.space(10)
      anchors.topMargin: Style.space(6)
      spacing: Style.space(6)

      Item {
        width: parent.width
        implicitHeight: Math.max(headText.implicitHeight, Style.space(18))

        TickBox {
          id: check
          visible: row.finding.fixable === true
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          checked: root.selected[row.finding.id] === true
          onToggled: root.toggleSelected(row.finding.id)
        }

        PlainText {
          id: glyph
          anchors.left: check.visible ? check.right : parent.left
          anchors.leftMargin: check.visible ? Style.space(10) : Style.space(4)
          anchors.top: parent.top
          text: root.severityGlyph(row.finding.severity)
          color: row.tint
          font.bold: true
        }

        Column {
          id: headText
          anchors.left: glyph.right
          anchors.leftMargin: Style.space(8)
          anchors.right: chevron.left
          anchors.rightMargin: Style.space(6)
          spacing: Style.space(1)

          PlainText {
            width: parent.width
            text: row.finding.label
            font.bold: true
            elide: Text.ElideRight
          }
          PlainText {
            width: parent.width
            visible: text !== ""
            text: row.finding.summary
            color: root.muted
            font.pixelSize: Style.font.caption
            elide: row.isOpen ? Text.ElideNone : Text.ElideRight
            wrapMode: row.isOpen ? Text.Wrap : Text.NoWrap
          }
        }

        PlainText {
          id: chevron
          anchors.right: parent.right
          anchors.top: parent.top
          text: row.isOpen ? String.fromCodePoint(0xF0140) : String.fromCodePoint(0xF0142) // chevron-down / chevron-right
          color: root.muted
          font.pixelSize: Style.font.caption
        }
      }

      // Expanded detail
      Column {
        visible: row.isOpen
        width: parent.width
        spacing: Style.space(6)

        Repeater {
          model: row.finding.detail
          PlainText {
            required property var modelData
            width: parent.width
            text: modelData
            color: root.muted
            font.pixelSize: Style.font.caption
            wrapMode: Text.Wrap
          }
        }

        Rectangle {
          visible: (row.finding.fix || []).length > 0
          width: parent.width
          implicitHeight: fixColumn.implicitHeight + Style.space(10)
          radius: Style.cornerRadius > 0 ? Style.space(4) : 0
          color: Qt.rgba(0, 0, 0, 0.22)

          Column {
            id: fixColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(6)
            spacing: Style.space(3)

            PlainText {
              text: strings.t("detail.fix")
              font.pixelSize: Style.font.caption
              font.bold: true
            }
            Repeater {
              model: row.finding.fix
              PlainText {
                required property var modelData
                width: fixColumn.width
                text: "$ " + modelData
                font.pixelSize: Style.font.caption
                wrapMode: Text.WrapAnywhere
              }
            }
          }
        }

        Repeater {
          model: row.finding.hint
          PlainText {
            required property var modelData
            width: parent.width
            text: strings.t("detail.update").arg(modelData)
            color: root.muted
            font.pixelSize: Style.font.caption
            wrapMode: Text.WrapAnywhere
          }
        }
      }
    }
  }
}

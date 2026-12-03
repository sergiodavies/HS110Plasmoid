/*
    SPDX-FileCopyrightText: 2026 Sergio Davies <sergio.davies@gmail.com>
    SPDX-License-Identifier: CC-BY-NC-SA-4.0
*/

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.extras as PlasmaExtras
import org.kde.plasma.plasma5support as P5Support
import org.kde.kirigami as Kirigami

PlasmoidItem {
    id: root

    readonly property var cfg: Plasmoid.configuration
    readonly property string helper: Qt.resolvedUrl("../code/hs110.py").toString().replace(/^file:\/\//, "")
    property int onCount: 0
    property int pendingConfirm: -1          // row waiting for confirmation
    property var pendingAction: null         // {action: "on"|"off"|"timer", secs}
    property int timerPanel: -1
    property real now: Date.now()
    property string summary: i18n("Waiting for plugs…")

    // After an upgrade that adds settings, a running plasmashell keeps the old
    // settings schema: the new "plugsJson" key does not exist until Plasma restarts.
    readonly property bool needsRestart: cfg.plugsJson === undefined
    readonly property string restartCommand: "systemctl --user restart plasma-plasmashell"

    toolTipMainText: i18n("Smart plugs")
    toolTipSubText: needsRestart
                    ? i18n("Restart Plasma to finish updating:\n%1", restartCommand) + "\n\n" + summary
                    : summary

    ListModel { id: plugs }

    // ---------- formatting ----------
    function fmtMinutes(m) {
        if (m < 60) return i18n("%1 min", m)
        const h = Math.floor(m / 60), r = m % 60
        return r ? i18n("%1 h %2 min", h, r) : i18n("%1 h", h)
    }
    function fmtRemaining(ms) {
        const s = Math.max(0, Math.round(ms / 1000))
        if (s < 60) return i18n("%1 s", s)
        return fmtMinutes(Math.ceil(s / 60))
    }
    function fmtEnergy(wh) {
        return wh < 1000 ? wh.toFixed(wh < 10 ? 2 : 1) + " Wh" : (wh / 1000).toFixed(2) + " kWh"
    }
    function fmtClock(t) {
        return Qt.formatTime(new Date(t), "hh:mm")
    }
    // Text describing the countdown of a plug row, or "" when none
    function timerText(active, end) {
        if (!active) return ""
        if (end > 0) return i18n("off in %1", fmtRemaining(end - now))
        return i18n("off-timer set")
    }
    function fmtDuration(ms) {
        const m = Math.floor(Math.max(0, ms) / 60000)
        return m < 1 ? i18n("<1 min") : fmtMinutes(m)
    }
    // "on for 4 h 30 min · 412 Wh measured since 18:30"
    // The on-time comes from the plug (on_time). Energy can only be measured from
    // the moment the widget first saw the plug on; if that is (about) the switch-on
    // time the "measured since" qualifier is dropped.
    function sessionText(onSince, energyWh, baseWh, baseTime) {
        let parts = []
        if (onSince > 0) parts.push(i18n("on for %1", fmtDuration(now - onSince)))
        if (energyWh >= 0 && baseWh >= 0) {
            const e = fmtEnergy(Math.max(0, energyWh - baseWh))
            const caughtStart = onSince > 0 && (baseTime - onSince) <= (Math.max(3, cfg.pollSeconds) + 5) * 1000
            parts.push(caughtStart ? i18n("%1 used", e) : i18n("%1 measured since %2", e, fmtClock(baseTime)))
        }
        return parts.join(" · ")
    }

    // ---------- model / config ----------
    function validAddress(a) {
        // Only hostname / IP characters: the address ends up in a shell command.
        return /^[0-9A-Za-z.:\-]+$/.test(a)
    }

    function rebuild() {
        let list = []
        try { list = JSON.parse(cfg.plugsJson || "[]") } catch (e) { list = [] }
        if (!Array.isArray(list)) list = []
        plugs.clear()
        for (const c of list) {
            plugs.append({
                name: String(c.name || i18n("Plug %1", plugs.count + 1)),
                address: String(c.address || "").trim(),
                iconName: String(c.icon || "plugins"),
                confirmOn: !!c.confirmOn,
                confirmOff: !!c.confirmOff,
                defaultMinutes: Number(c.timer) || 0,
                powered: false, ok: false, watts: -1, error: "", busy: false,
                energyWh: -1, baseWh: -1, baseTime: 0, onSince: 0,
                timerActive: false, timerEnd: 0, localEnd: 0
            })
        }
        pendingConfirm = -1
        pendingAction = null
        timerPanel = -1
        refresh()
    }

    function rowsFor(ip) {
        let rows = []
        for (let i = 0; i < plugs.count; ++i)
            if (plugs.get(i).address === ip) rows.push(i)
        return rows
    }

    function updateSummary() {
        let lines = [], on = 0
        for (let i = 0; i < plugs.count; ++i) {
            const p = plugs.get(i)
            let s
            if (!p.ok) {
                s = i18n("unreachable") + (p.error ? " – " + p.error : "")
            } else if (!p.powered) {
                s = i18n("off")
            } else {
                on++
                let parts = [i18n("on")]
                if (p.watts >= 0) parts.push(p.watts.toFixed(1) + " W")
                const e = sessionText(p.onSince, p.energyWh, p.baseWh, p.baseTime); if (e) parts.push(e)
                const t = timerText(p.timerActive, p.timerEnd); if (t) parts.push(t)
                s = parts.join(", ")
            }
            lines.push(p.name + ": " + s)
        }
        onCount = on
        summary = lines.length ? lines.join("\n") : i18n("No plugs configured")
    }

    // ---------- talking to the helper ----------
    P5Support.DataSource {
        id: exec
        engine: "executable"
        connectedSources: []
        onNewData: (sourceName, data) => {
            disconnectSource(sourceName)
            root.handleOutput(sourceName, data["stdout"] || "", data["stderr"] || "")
        }
        function run(cmd) { connectSource(cmd) }
    }
    function py(args) { return "python3 '" + helper + "' " + args }

    function refresh() {
        let ips = []
        for (let i = 0; i < plugs.count; ++i) {
            const a = plugs.get(i).address
            if (validAddress(a)) ips.push(a)
            else plugs.setProperty(i, "error", i18n("Invalid address"))
        }
        ips = ips.filter((a, k) => ips.indexOf(a) === k)      // de-duplicate
        if (ips.length) exec.run(py("status " + ips.join(" ")))
    }

    // Every user action goes through request(): it asks for confirmation when the
    // plug is configured for it, otherwise performs it straight away.
    //   "on"    – switch on; secs > 0 arms the plug's off-countdown
    //   "off"   – switch off (clears any countdown)
    //   "timer" – on a running plug: switch off after secs (0 = cancel timer);
    //             on a plug that is off it means "on for secs"
    function request(i, action, secs) {
        const p = plugs.get(i)
        timerPanel = -1
        if (action === "timer" && !p.powered && secs > 0) action = "on"
        const need = (action === "on" && p.confirmOn)
                  || (action === "off" && p.confirmOff)
                  || (action === "timer" && secs > 0 && p.confirmOff)
        if (need) {
            pendingConfirm = i
            pendingAction = { action: action, secs: secs }
            confirmTimeout.restart()
            return
        }
        perform(i, action, secs)
    }

    function perform(i, action, secs) {
        pendingConfirm = -1
        pendingAction = null
        const p = plugs.get(i)
        if (!validAddress(p.address)) return
        plugs.setProperty(i, "busy", true)
        plugs.setProperty(i, "localEnd", secs > 0 ? Date.now() + secs * 1000 : 0)
        if (action === "on")       exec.run(py("set " + p.address + " on " + secs))
        else if (action === "off") exec.run(py("set " + p.address + " off"))
        else                       exec.run(py("timer " + p.address + " " + secs))
    }

    function confirmText(name, a) {
        if (!a) return ""
        if (a.action === "on")
            return a.secs > 0 ? i18n("Switch on %1 for %2?", name, fmtMinutes(Math.round(a.secs / 60)))
                              : i18n("Switch on %1?", name)
        if (a.action === "off") return i18n("Switch off %1?", name)
        return i18n("Switch off %1 in %2?", name, fmtMinutes(Math.round(a.secs / 60)))
    }
    function confirmButton(a) {
        return a && a.action === "on" ? i18n("Switch on") : i18n("Switch off")
    }

    function handleOutput(source, stdout, stderr) {
        let list
        try {
            list = JSON.parse(stdout)
        } catch (e) {
            // helper did not run (python3 missing?) – mark everything as failed
            for (let i = 0; i < plugs.count; ++i) {
                plugs.setProperty(i, "ok", false)
                plugs.setProperty(i, "busy", false)
                plugs.setProperty(i, "error", stderr.trim() || i18n("Helper failed"))
            }
            updateSummary()
            return
        }
        const t = Date.now()
        now = t
        for (const r of list) for (const i of rowsFor(r.ip)) {
            const p = plugs.get(i)
            const energy = (r.energy_wh === null || r.energy_wh === undefined) ? -1 : r.energy_wh

            // switch-on time from the plug's own on_time counter
            const onSince = (r.ok && r.on && r.on_time !== null && r.on_time !== undefined)
                            ? t - r.on_time * 1000 : 0
            // energy baseline: taken when we first see the plug on, and retaken if the
            // plug's on_time shows it was cycled off/on between two polls
            if (r.ok && r.on) {
                const restarted = onSince > 0 && p.baseWh >= 0 && onSince > p.baseTime + 2000
                if (!p.powered || p.baseWh < 0 || restarted) {
                    plugs.setProperty(i, "baseWh", energy)
                    plugs.setProperty(i, "baseTime", t)
                }
            } else if (r.ok) {
                plugs.setProperty(i, "baseWh", -1)
            }
            plugs.setProperty(i, "onSince", onSince)

            // countdown: prefer the plug's own "remain", else what we asked for
            if (r.countdown) {
                let end = 0
                if (r.countdown.remain !== null && r.countdown.remain !== undefined)
                    end = t + r.countdown.remain * 1000
                else if (p.localEnd > t)
                    end = p.localEnd
                plugs.setProperty(i, "timerActive", true)
                plugs.setProperty(i, "timerEnd", end)
            } else {
                plugs.setProperty(i, "timerActive", false)
                plugs.setProperty(i, "timerEnd", 0)
            }

            plugs.setProperty(i, "ok", r.ok)
            plugs.setProperty(i, "powered", r.on)
            plugs.setProperty(i, "watts", r.power === null ? -1 : r.power)
            plugs.setProperty(i, "energyWh", energy)
            plugs.setProperty(i, "error", r.error)
            if (source.indexOf("' set ") >= 0 || source.indexOf("' timer ") >= 0)
                plugs.setProperty(i, "busy", false)
        }
        updateSummary()
    }

    Timer {
        interval: Math.max(3, cfg.pollSeconds) * 1000
        running: true
        repeat: true
        onTriggered: root.refresh()
    }
    Timer {                          // keeps the countdown text moving between polls
        interval: 1000
        running: root.expanded
        repeat: true
        onTriggered: root.now = Date.now()
    }
    Timer {
        id: confirmTimeout
        interval: 10000
        onTriggered: { root.pendingConfirm = -1; root.pendingAction = null }
    }

    Connections {
        target: Plasmoid.configuration
        function onValueChanged() { rebuildDelay.restart() }
    }
    Timer { id: rebuildDelay; interval: 200; onTriggered: root.rebuild() }

    onExpandedChanged: if (expanded) refresh(); else timerPanel = -1
    Component.onCompleted: rebuild()

    // ---------- panel icon ----------
    compactRepresentation: MouseArea {
        id: compact
        hoverEnabled: true
        onClicked: root.expanded = !root.expanded

        Kirigami.Icon {
            anchors.fill: parent
            source: Plasmoid.icon
            active: compact.containsMouse
            opacity: root.onCount > 0 ? 1.0 : 0.6
        }
        Rectangle {
            visible: root.onCount > 0 || root.needsRestart
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            width: Math.max(height, countLabel.implicitWidth + 4)
            height: Math.round(parent.height * 0.45)
            radius: height / 2
            color: root.needsRestart ? Kirigami.Theme.negativeTextColor : Kirigami.Theme.highlightColor
            PlasmaComponents.Label {
                id: countLabel
                anchors.centerIn: parent
                text: root.needsRestart ? "!" : root.onCount
                font.pixelSize: parent.height * 0.75
                color: Kirigami.Theme.highlightedTextColor
            }
        }
    }

    // ---------- popup ----------
    fullRepresentation: ColumnLayout {
        Layout.minimumWidth: Kirigami.Units.gridUnit * 22
        Layout.preferredWidth: Kirigami.Units.gridUnit * 24
        // Plasma popups keep their size; a minimum that follows the content makes the
        // popup grow when the timer panel or the restart notice appears.
        Layout.minimumHeight: implicitHeight
        Layout.preferredHeight: implicitHeight
        spacing: Kirigami.Units.smallSpacing

        RowLayout {
            Layout.fillWidth: true
            PlasmaExtras.Heading {
                level: 3
                text: i18n("Smart plugs")
                Layout.fillWidth: true
            }
            PlasmaComponents.ToolButton {
                icon.name: "view-refresh"
                display: QQC2.AbstractButton.IconOnly
                text: i18n("Refresh now")
                onClicked: root.refresh()
                QQC2.ToolTip.text: text
                QQC2.ToolTip.visible: hovered
                QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
            }
        }
        // ---- "restart Plasma" notice ----
        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: root.needsRestart
            type: Kirigami.MessageType.Warning
            text: i18n("Restart Plasma to finish updating this widget. Until then, changes to the plug settings are not saved. Run this in a terminal:")
            actions: [
                Kirigami.Action {
                    text: i18n("Copy command")
                    icon.name: "edit-copy"
                    onTriggered: { restartCmd.selectAll(); restartCmd.copy(); restartCmd.deselect() }
                }
            ]
        }
        TextEdit {
            id: restartCmd
            Layout.fillWidth: true
            visible: root.needsRestart
            text: root.restartCommand
            readOnly: true
            selectByMouse: true
            wrapMode: TextEdit.WrapAnywhere
            font: Kirigami.Theme.fixedWidthFont
            color: Kirigami.Theme.textColor
            selectionColor: Kirigami.Theme.highlightColor
            selectedTextColor: Kirigami.Theme.highlightedTextColor
        }

        Kirigami.Separator { Layout.fillWidth: true }

        PlasmaExtras.PlaceholderMessage {
            Layout.fillWidth: true
            Layout.margins: Kirigami.Units.largeSpacing
            visible: plugs.count === 0
            iconName: Plasmoid.icon
            text: i18n("No plugs configured")
            explanation: i18n("Add the IP addresses of your plugs in the widget settings.")
            helpfulAction: Kirigami.Action {
                text: i18n("Configure…")
                icon.name: "configure"
                onTriggered: Plasmoid.internalAction("configure").trigger()
            }
        }

        PlasmaComponents.ScrollView {
            visible: plugs.count > 0
            id: scroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: Math.min(plugColumn.implicitHeight, Kirigami.Units.gridUnit * 30)
            contentWidth: availableWidth
            QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff

        ColumnLayout {
        id: plugColumn
        width: scroll.availableWidth
        spacing: Kirigami.Units.smallSpacing

        Repeater {
            model: plugs
            delegate: ColumnLayout {
                id: row
                readonly property int plugIndex: index
                readonly property bool confirming: root.pendingConfirm === plugIndex
                Layout.fillWidth: true
                spacing: Kirigami.Units.smallSpacing

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.largeSpacing

                    Kirigami.Icon {
                        source: model.iconName
                        implicitWidth: Kirigami.Units.iconSizes.medium
                        implicitHeight: Kirigami.Units.iconSizes.medium
                        opacity: model.powered ? 1.0 : 0.4
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        PlasmaComponents.Label {
                            text: model.name
                            font.bold: true
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                        }
                        // line 1: state / live power
                        PlasmaComponents.Label {
                            visible: !row.confirming
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            opacity: 0.8
                            font: Kirigami.Theme.smallFont
                            text: {
                                if (!model.ok)
                                    return model.error ? i18n("Unreachable – %1", model.address) : i18n("Connecting…")
                                if (!model.powered) return i18n("Off · %1", model.address)
                                return model.watts >= 0 ? i18n("On · %1 W", model.watts.toFixed(1)) : i18n("On")
                            }
                        }
                        // line 2: energy used since switched on
                        PlasmaComponents.Label {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            opacity: 0.8
                            font: Kirigami.Theme.smallFont
                            visible: !row.confirming && model.ok && model.powered && text !== ""
                            text: model.ok && model.powered
                                  ? root.sessionText(model.onSince, model.energyWh, model.baseWh, model.baseTime) : ""
                        }
                        // line 3: countdown
                        PlasmaComponents.Label {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            font: Kirigami.Theme.smallFont
                            color: Kirigami.Theme.neutralTextColor
                            visible: !row.confirming && model.ok && model.timerActive
                            text: model.timerActive
                                  ? "⏱ " + root.timerText(model.timerActive, model.timerEnd) : ""
                        }
                        // confirmation question, shown in place of the status lines so the
                        // row (and the popup) keeps its size
                        PlasmaComponents.Label {
                            visible: row.confirming
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                            color: Kirigami.Theme.neutralTextColor
                            text: row.confirming ? root.confirmText(model.name, root.pendingAction) : ""
                        }
                    }
                    PlasmaComponents.BusyIndicator {
                        visible: model.busy && !row.confirming
                        running: model.busy
                        implicitWidth: Kirigami.Units.iconSizes.small
                        implicitHeight: Kirigami.Units.iconSizes.small
                    }
                    PlasmaComponents.ToolButton {
                        visible: !row.confirming
                        icon.name: "chronometer"
                        display: QQC2.AbstractButton.IconOnly
                        text: model.powered ? i18n("Switch off after…") : i18n("Switch on for…")
                        enabled: model.ok && !model.busy
                        checkable: true
                        checked: root.timerPanel === row.plugIndex
                        onClicked: root.timerPanel = (root.timerPanel === row.plugIndex ? -1 : row.plugIndex)
                        QQC2.ToolTip.text: text
                        QQC2.ToolTip.visible: hovered
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                    }
                    PlasmaComponents.Switch {
                        visible: !row.confirming
                        checked: model.powered
                        enabled: model.ok && !model.busy
                        onToggled: {
                            if (checked) root.request(row.plugIndex, "on", model.defaultMinutes * 60)
                            else root.request(row.plugIndex, "off", 0)
                            // keep showing the real state until the plug confirms it
                            checked = Qt.binding(() => model.powered)
                        }
                    }
                    // confirmation buttons (replace timer button and switch)
                    PlasmaComponents.Button {
                        visible: row.confirming
                        text: root.confirmButton(root.pendingAction)
                        icon.name: root.pendingAction && root.pendingAction.action === "on"
                                   ? "system-run" : "system-shutdown"
                        onClicked: if (root.pendingAction)
                            root.perform(row.plugIndex, root.pendingAction.action, root.pendingAction.secs)
                    }
                    PlasmaComponents.ToolButton {
                        visible: row.confirming
                        icon.name: "dialog-cancel"
                        display: QQC2.AbstractButton.IconOnly
                        text: i18n("Cancel")
                        onClicked: { root.pendingConfirm = -1; root.pendingAction = null }
                        QQC2.ToolTip.text: text
                        QQC2.ToolTip.visible: hovered
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                    }
                }

                // ---- timer panel ----
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: Kirigami.Units.iconSizes.medium + Kirigami.Units.largeSpacing
                    visible: root.timerPanel === row.plugIndex
                    spacing: Kirigami.Units.smallSpacing

                    PlasmaComponents.Label {
                        text: model.powered ? i18n("Switch off after:") : i18n("Switch on for:")
                        font: Kirigami.Theme.smallFont
                    }
                    Flow {
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing
                        Repeater {
                            model: [15, 30, 60, 120, 240]
                            delegate: PlasmaComponents.Button {
                                text: root.fmtMinutes(modelData)
                                onClicked: root.request(row.plugIndex, "timer", modelData * 60)
                            }
                        }
                    }
                    RowLayout {
                        PlasmaComponents.SpinBox {
                            id: customMinutes
                            from: 1
                            to: 1440
                            value: 90
                            editable: true
                        }
                        PlasmaComponents.Label { text: i18n("min") }
                        PlasmaComponents.Button {
                            text: i18n("Start")
                            icon.name: "chronometer-start"
                            onClicked: root.request(row.plugIndex, "timer", customMinutes.value * 60)
                        }
                        PlasmaComponents.Button {
                            visible: model.timerActive
                            text: i18n("Cancel timer")
                            icon.name: "chronometer-reset"
                            onClicked: root.request(row.plugIndex, "timer", 0)
                        }
                    }
                }
            }
        }
        }
        }
    }
}

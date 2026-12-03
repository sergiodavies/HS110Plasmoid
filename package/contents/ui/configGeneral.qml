/*
    SPDX-FileCopyrightText: 2026 Sergio Davies <sergio.davies@gmail.com>
    SPDX-License-Identifier: CC-BY-NC-SA-4.0
*/

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM
import org.kde.iconthemes as KIconThemes

KCM.SimpleKCM {
    id: page

    // the whole plug list, stored as JSON
    // var, not string: stays undefined when the running Plasma does not know the
    // key yet (old settings schema still loaded) – used to show the restart notice
    property var cfg_plugsJson
    readonly property bool needsRestart: cfg_plugsJson === undefined
    readonly property string restartCommand: "systemctl --user restart plasma-plasmashell"
    property alias cfg_pollSeconds: poll.value


    readonly property int maxPlugs: 16
    property bool loading: true

    ListModel { id: plugModel }

    function validAddress(a) { return /^[0-9A-Za-z.:\-]+$/.test(a) }

    function newPlug(n) {
        return { name: i18n("Plug %1", n), address: "", icon: "plugins",
                 confirmOn: false, confirmOff: false, timer: 0 }
    }

    function load() {
        let list = []
        try { list = JSON.parse(cfg_plugsJson || "[]") } catch (e) { list = [] }
        if (!Array.isArray(list) || list.length === 0)
            list = [newPlug(1)]
        plugModel.clear()
        for (const c of list) {
            const d = newPlug(plugModel.count + 1)
            plugModel.append({
                name: String(c.name || d.name),
                address: String(c.address || ""),
                icon: String(c.icon || d.icon),
                confirmOn: !!c.confirmOn,
                confirmOff: !!c.confirmOff,
                timer: Number(c.timer) || 0
            })
        }
        count.value = plugModel.count
        loading = false
    }

    function save() {
        if (loading) return
        let list = []
        for (let i = 0; i < plugModel.count; ++i) {
            const p = plugModel.get(i)
            list.push({ name: p.name, address: p.address.trim(), icon: p.icon,
                        confirmOn: p.confirmOn, confirmOff: p.confirmOff, timer: p.timer })
        }
        cfg_plugsJson = JSON.stringify(list)
    }

    function setField(i, key, value) {
        plugModel.setProperty(i, key, value)
        save()
    }

    function resize(n) {
        while (plugModel.count < n) plugModel.append(newPlug(plugModel.count + 1))
        while (plugModel.count > n) plugModel.remove(plugModel.count - 1)
        save()
    }

    function move(from, to) {
        if (to < 0 || to >= plugModel.count) return
        plugModel.move(from, to, 1)
        save()
    }

    Component.onCompleted: load()

    ColumnLayout {
        spacing: Kirigami.Units.largeSpacing

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: page.needsRestart
            type: Kirigami.MessageType.Error
            text: i18n("Restart Plasma to finish updating this widget. Until then, changes made here will not be saved. Run this in a terminal:")
            actions: [
                Kirigami.Action {
                    text: i18n("Copy command")
                    icon.name: "edit-copy"
                    onTriggered: { restartCmd.selectAll(); restartCmd.copy(); restartCmd.deselect() }
                }
            ]
        }
        QQC2.TextField {
            id: restartCmd
            Layout.fillWidth: true
            visible: page.needsRestart
            text: page.restartCommand
            readOnly: true
            font: Kirigami.Theme.fixedWidthFont
        }

        Kirigami.FormLayout {
            Layout.fillWidth: true
            QQC2.SpinBox {
                id: count
                Kirigami.FormData.label: i18n("Number of plugs:")
                from: 1
                to: page.maxPlugs
                onValueModified: page.resize(value)
            }
            QQC2.SpinBox {
                id: poll
                Kirigami.FormData.label: i18n("Refresh every (s):")
                from: 3
                to: 600
            }
        }

        Repeater {
            model: plugModel
            delegate: QQC2.GroupBox {
                id: box
                readonly property int idx: index
                Layout.fillWidth: true
                title: i18n("Plug %1", idx + 1)

                KIconThemes.IconDialog {
                    id: iconDialog
                    onIconNameChanged: if (iconName) page.setField(box.idx, "icon", iconName)
                }

                GridLayout {
                    anchors.fill: parent
                    columns: 2
                    columnSpacing: Kirigami.Units.largeSpacing

                    QQC2.Label { text: i18n("Name:"); Layout.alignment: Qt.AlignRight }
                    QQC2.TextField {
                        Layout.fillWidth: true
                        text: model.name
                        onTextEdited: page.setField(box.idx, "name", text)
                    }

                    QQC2.Label { text: i18n("IP address:"); Layout.alignment: Qt.AlignRight }
                    QQC2.TextField {
                        id: addr
                        Layout.fillWidth: true
                        text: model.address
                        placeholderText: "10.0.0.9"
                        color: text === "" || page.validAddress(text.trim())
                               ? Kirigami.Theme.textColor : Kirigami.Theme.negativeTextColor
                        onTextEdited: page.setField(box.idx, "address", text)
                    }

                    QQC2.Label { text: i18n("Icon:"); Layout.alignment: Qt.AlignRight }
                    RowLayout {
                        QQC2.Button {
                            icon.name: model.icon
                            icon.width: Kirigami.Units.iconSizes.medium
                            icon.height: Kirigami.Units.iconSizes.medium
                            text: i18n("Choose…")
                            onClicked: iconDialog.open()
                        }
                        QQC2.TextField {
                            Layout.fillWidth: true
                            text: model.icon
                            placeholderText: i18n("icon name")
                            onTextEdited: page.setField(box.idx, "icon", text)
                        }
                    }

                    QQC2.Label { text: i18n("Confirm:"); Layout.alignment: Qt.AlignRight }
                    RowLayout {
                        QQC2.CheckBox {
                            text: i18n("before switching on")
                            checked: model.confirmOn
                            onToggled: page.setField(box.idx, "confirmOn", checked)
                        }
                        QQC2.CheckBox {
                            text: i18n("before switching off")
                            checked: model.confirmOff
                            onToggled: page.setField(box.idx, "confirmOff", checked)
                        }
                    }

                    QQC2.Label { text: i18n("Switch on for:"); Layout.alignment: Qt.AlignRight }
                    RowLayout {
                        QQC2.SpinBox {
                            from: 0
                            to: 1440
                            value: model.timer
                            editable: true
                            onValueModified: page.setField(box.idx, "timer", value)
                        }
                        QQC2.Label { text: i18n("min (0 = no limit)") }
                    }

                    Item { Layout.preferredWidth: 1 }
                    RowLayout {
                        QQC2.Button {
                            icon.name: "go-up"
                            text: i18n("Move up")
                            enabled: box.idx > 0
                            onClicked: page.move(box.idx, box.idx - 1)
                        }
                        QQC2.Button {
                            icon.name: "go-down"
                            text: i18n("Move down")
                            enabled: box.idx < plugModel.count - 1
                            onClicked: page.move(box.idx, box.idx + 1)
                        }
                        QQC2.Button {
                            icon.name: "edit-delete-remove"
                            text: i18n("Remove")
                            enabled: plugModel.count > 1
                            onClicked: {
                                plugModel.remove(box.idx)
                                count.value = plugModel.count
                                page.save()
                            }
                        }
                    }
                }
            }
        }
    }
}

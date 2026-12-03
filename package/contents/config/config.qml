/*
    SPDX-FileCopyrightText: 2026 Sergio Davies <sergio.davies@gmail.com>
    SPDX-License-Identifier: CC-BY-NC-SA-4.0
*/

import QtQuick
import org.kde.plasma.configuration

ConfigModel {
    ConfigCategory {
        name: i18n("Plugs")
        icon: "preferences-system-power-management"
        source: "configGeneral.qml"
    }
}

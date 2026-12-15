/*
    SPDX-FileCopyrightText: 2025 izll
    SPDX-License-Identifier: GPL-3.0-or-later
*/

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    id: configPage

    property string cfg_language
    property string cfg_credentialsPath
    property string cfg_baseUrl
    property string cfg_apiKey
    property string cfg_proxyUrl

    // Translation helper
    Translations {
        id: trans
        currentLanguage: cfg_language || "system"
    }

    function tr(text) { return trans.tr(text); }

    Kirigami.FormLayout {
        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: tr("Authentication")
        }

        // Stored as credentialsPath, its name from when it pointed at the
        // credentials file. The widget no longer reads that file; an old
        // ".../.credentials.json" value stands for its folder.
        QQC2.TextField {
            id: credentialsPathField
            Kirigami.FormData.label: tr("Claude config folder:")
            placeholderText: "~/.claude"
            text: cfg_credentialsPath
            onTextChanged: cfg_credentialsPath = text
            Layout.fillWidth: true
        }

        QQC2.Label {
            visible: /\.json$/i.test((cfg_credentialsPath || "").trim())
            text: tr("Only the folder of this file is used.")
            color: Kirigami.Theme.neutralTextColor
            wrapMode: Text.WordWrap
            Layout.fillWidth: true
            Layout.preferredWidth: Kirigami.Units.gridUnit * 20
        }

        QQC2.Label {
            text: tr("Claude Code's config folder for this account. The widget asks Claude Code for usage and account details and never reads its sign-in files. The same folder is used for token stats. Leave empty to use $CLAUDE_CONFIG_DIR, or ~/.claude when it is not set.")
            font.italic: true
            opacity: 0.7
            wrapMode: Text.WordWrap
            Layout.fillWidth: true
            Layout.preferredWidth: Kirigami.Units.gridUnit * 20
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: tr("Custom usage endpoint (API key)")
        }

        QQC2.TextField {
            id: baseUrlField
            Kirigami.FormData.label: tr("Base URL:")
            placeholderText: "https://api.anthropic.com"
            text: cfg_baseUrl
            onTextChanged: cfg_baseUrl = text
            Layout.fillWidth: true
        }

        QQC2.Label {
            text: tr("Leave empty to get usage from Claude Code (default)")
            font.italic: true
            opacity: 0.7
            Layout.fillWidth: true
        }

        QQC2.TextField {
            id: apiKeyField
            Kirigami.FormData.label: tr("API key:")
            placeholderText: "sk-ant-..."
            text: cfg_apiKey
            echoMode: TextInput.Password
            enabled: cfg_baseUrl !== ""
            onTextChanged: cfg_apiKey = text
            Layout.fillWidth: true
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: tr("Network")
        }

        QQC2.TextField {
            id: proxyField
            Kirigami.FormData.label: tr("Proxy:")
            placeholderText: "http://proxy:8080"
            text: cfg_proxyUrl
            onTextChanged: cfg_proxyUrl = text
            Layout.fillWidth: true
        }

        QQC2.Label {
            text: tr("Proxy for the widget's own requests, e.g. http://proxy:8080 or socks5h://127.0.0.1:1080. Claude Code, which fetches the usage, supports only http(s) proxies, so a SOCKS proxy applies to service status and update checks only. Leave empty to connect directly (HTTPS_PROXY and ALL_PROXY are still honoured). Not used with a custom base URL.")
            font.italic: true
            opacity: 0.7
            wrapMode: Text.WordWrap
            Layout.fillWidth: true
            Layout.preferredWidth: Kirigami.Units.gridUnit * 20
        }
    }
}

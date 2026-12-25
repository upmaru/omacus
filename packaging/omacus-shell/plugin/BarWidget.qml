import QtQuick
import qs.Commons
import qs.Ui
import "Status.js" as Status

BarWidget {
  id: root
  moduleName: "upmaru.omacus"

  // Only the shell's own bar offers this. Another one may show the widget without it.
  readonly property var service: bar && bar.shell ? bar.shell.serviceFor("upmaru.omacus") : null
  readonly property string situation: service ? service.situation : "noService"
  readonly property var look: Status.LOOKS[situation]
  readonly property string word: strings.t("word." + look.word)
  readonly property string explanation: strings.t("heading." + situation) + "\n" + strings.t("sentence." + situation)
  readonly property string action: !service ? "" : strings.t(service.desktopMissing ? "desktop.missing" : "desktop.open")

  function open() {
    if (service) service.open()
  }

  // The bar only takes the text when the pointer arrives.
  function showTooltip() {
    if (bar && button.tooltipHovered) bar.showTooltip(button, button.tooltipText)
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Accessible.role: Accessible.Button
  Accessible.name: strings.t("name").arg(word)
  Accessible.description: explanation + "\n" + action
  Accessible.onPressAction: open()

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Connections {
    target: root.service
    // A click takes the tooltip away.
    function onDesktopNotFound() { root.showTooltip() }
  }

  // The button lets a double click through to the bar, which would change its background.
  MouseArea {
    anchors.fill: parent
    onDoubleClicked: {}
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.look.icon
    // A bar on the side has no room for the word.
    labelText: root.vertical ? "" : root.word
    active: root.look.trouble
    tooltipText: root.explanation + (root.action ? "\n" + root.action : "")
    pressFeedbackButtons: Qt.LeftButton
    onTooltipTextChanged: root.showTooltip()
    onTooltipHoveredChanged: if (tooltipHovered && root.service) root.service.look()
    onPressed: function(mouseButton) { if (mouseButton === Qt.LeftButton) root.open() }
  }
}

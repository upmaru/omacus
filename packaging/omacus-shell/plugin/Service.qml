import QtQuick
import Quickshell.Io
import qs.Commons
import "Status.js" as Status

// Asks the installed command. The shell runs one of these for the bars of all monitors,
// and ends it when the owner turns the widget off.
Item {
  id: root

  // Set by the shell.
  property var shell: null

  property string situation: "connecting"
  property bool desktopMissing: false
  signal desktopNotFound()

  // Each call starts a whole Erlang system, so they are rare.
  readonly property int interval: 60000
  // The command gives up by itself after 10 seconds.
  readonly property int patience: 15
  readonly property int tick: 5000
  // In bytes.
  readonly property int limit: 4096
  readonly property bool locked: !!shell && shell.sessionLocked === true
  property double askedAt: 0
  property double answeredAt: 0

  // By the clock on the wall, because the others stop while the computer sleeps.
  function age(time) {
    var passed = Date.now() - time
    return passed < 0 ? Infinity : passed
  }

  function ask(after) {
    if (locked || command.running || age(askedAt) < after) return
    askedAt = Date.now()
    command.output = ""
    command.answered = false
    command.running = true
    desktop.running = true
  }

  function answer(situation) {
    if (command.answered) return
    command.answered = true
    // If the computer slept during the call, nobody knows how old the answer is.
    var late = age(askedAt) > 2 * patience * 1000
    if (late) askedAt = 0
    answeredAt = late ? 0 : Date.now()
    root.situation = late ? "checking" : situation
  }

  // The pointer is on the widget, so what it says should be recent.
  function look() {
    desktop.running = true
    ask(10000)
  }

  function open() {
    if (opening.running) return
    opening.restart()
    desktop.wanted = true
    desktop.running = true
  }

  // After a lock nothing is known, until the next answer.
  onLockedChanged: if (locked) {
    askedAt = 0
    answeredAt = 0
    situation = "checking"
  }

  Timer {
    interval: root.tick
    running: !root.locked
    repeat: true
    triggeredOnStart: true
    onTriggered: {
      if (root.answeredAt > 0 && root.age(root.answeredAt) > root.interval + root.patience * 1000 + 2 * root.tick)
        root.situation = "checking"
      root.ask(root.interval)
    }
  }

  Process {
    id: command
    property string output: ""
    property bool answered: true

    // Linux ends the call if the shell ends first, in whatever way.
    command: ["/usr/bin/setpriv", "--pdeathsig", "KILL", "/usr/bin/omacus", "status", "--json"]
    stdout: SplitParser {
      // Without a marker nothing is kept back, so a flood without lines is seen too.
      splitMarker: ""
      onRead: function(data) {
        if (command.answered) return
        command.output += data
        if (Status.bytes(command.output) <= root.limit) return
        root.answer("unreadable")
        command.signal(9)
      }
    }
    onExited: function(code, status) { root.answer(Status.situation(status === 0, code, output)) }
    // Without an exit if it could not even start.
    onRunningChanged: if (!running) root.answer("noCommand")
  }

  // In seconds, because a single timer runs out early if the shell is busy when it starts.
  Timer {
    property int waited: 0

    interval: 1000
    running: command.running
    repeat: true
    onRunningChanged: waited = 0
    onTriggered: {
      waited++
      if (waited < root.patience) return
      root.answer("noResponse")
      command.signal(9)
    }
  }

  Process {
    id: desktop
    property bool wanted: false

    command: ["/usr/bin/test", "-x", "/usr/bin/omacus-desktop"]
    onExited: function(code) {
      root.desktopMissing = code !== 0
      if (!wanted) return
      wanted = false
      if (root.desktopMissing) root.desktopNotFound()
      else Util.execArgv(["omarchy-launch-or-focus", "com.upmaru.omacus.app", "uwsm-app -- /usr/bin/omacus-desktop"])
    }
  }

  // Until the window is there, more clicks would open more of them.
  Timer {
    id: opening
    interval: 3000
  }
}

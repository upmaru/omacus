.pragma library

// What an answer of `omacus status --json` means, in the situations of the desktop's
// Now screen. Nothing of the answer itself is ever displayed.

// The exit codes that come with an error, from lib/omacus/cli.ex.
var FAILURES = {
  3: ["not_set_up", "notSetUp"],
  4: ["not_running", "notRunning"],
  5: ["unverified", "notVerified"],
  6: ["refused", "notOwner"],
  7: ["unsupported", "version"],
  8: ["unreadable", "unreadable"],
  9: ["lost", "noResponse"]
}
var HEALTH = ["ready", "starting", "failed"]

// The words, and whether the bar shows them in its color for trouble. Those without it
// have not failed: the service works, or nothing is known about it.
var LOOKS = {
  ready: { word: "ready", icon: "󰗡", trouble: false },
  starting: { word: "starting", icon: "󰋽", trouble: false },
  connecting: { word: "connecting", icon: "󰋽", trouble: false },
  checking: { word: "connecting", icon: "󰋽", trouble: false },
  notSetUp: { word: "notSetUp", icon: "󰋽", trouble: false },
  noCommand: { word: "notChecked", icon: "󰋽", trouble: false },
  noAnswer: { word: "notChecked", icon: "󰋽", trouble: false },
  noService: { word: "notChecked", icon: "󰋽", trouble: false },
  failed: { word: "failed", icon: "󰅚", trouble: true },
  notRunning: { word: "offline", icon: "󰅚", trouble: true },
  noResponse: { word: "offline", icon: "󰅚", trouble: true },
  notOwner: { word: "noAccess", icon: "󰅚", trouble: true },
  notVerified: { word: "notVerified", icon: "󰅚", trouble: true },
  version: { word: "incompatible", icon: "󰅚", trouble: true },
  unreadable: { word: "incompatible", icon: "󰅚", trouble: true }
}

// The length of a text in UTF-8. Each half of a surrogate pair counts as two.
function bytes(text) {
  var count = 0
  for (var i = 0; i < text.length; i++) {
    var code = text.charCodeAt(i)
    count += code < 0x80 ? 1 : code < 0x800 || (code >= 0xd800 && code < 0xe000) ? 2 : 3
  }
  return count
}

// `ended` is false if a signal ended the command.
function situation(ended, code, output) {
  // From setpriv or env, if there is no such program or it cannot run.
  if (ended && (code === 126 || code === 127)) return "noCommand"
  if (!ended || (code !== 0 && !FAILURES[code])) return "noAnswer"
  var answer
  try {
    answer = JSON.parse(output)
  } catch (error) {
    return "unreadable"
  }
  if (answer === null || typeof answer !== "object") return "unreadable"
  if (code !== 0) return answer.error === FAILURES[code][0] ? FAILURES[code][1] : "unreadable"
  return typeof answer.target === "string" && HEALTH.indexOf(answer.health) !== -1 ? answer.health : "unreadable"
}

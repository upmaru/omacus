# Omacus in the Omarchy bar

The package `omacus-shell` adds a widget that shows whether Omacus works on this computer, and an example of a shortcut. Installing it changes nothing in the bar or in your home directory.

It needs Omarchy 4.6, whose bar loads such widgets. Omacus works without it.

## Turn it on

```sh
mkdir -p ~/.config/omarchy/plugins
ln -s /usr/share/omacus-shell/plugin ~/.config/omarchy/plugins/upmaru.omacus
omarchy-shell shell rescanPlugins
omarchy plugin enable upmaru.omacus --section right
```

Omarchy adds the widget to `~/.config/omarchy/shell.json`. Move it like any other with `omarchy bar move upmaru.omacus`.

After an update of the package, run `omarchy-shell shell reloadPlugins`. The bar goes on with the old version until then.

## Turn it off

```sh
omarchy plugin disable upmaru.omacus
```

To take it out completely, run this before you remove the package:

```sh
omarchy plugin remove upmaru.omacus
```

It takes the widget off the bar and removes the link, not the files of the package.

## What it shows

An icon and a word. Trouble has the bar's alert color. Point at the widget for an explanation. A bar at the side has no room for the word, so there it shows only the icon. The words are the same as beside "This computer" in the Omacus app.

| Word | Alert color | Meaning |
| --- | --- | --- |
| Ready | | The service recently reached ExOS. It does not mean that agents can work. |
| Starting | | The service has not finished checking ExOS. |
| Failed | Yes | The service runs, but cannot reach ExOS. |
| Connecting | | There is no answer yet, or the last one is too old to show. |
| Offline | Yes | The service is not running, or did not answer in time. |
| Not set up | | This computer has no Omacus service. |
| No access | Yes | The service belongs to another account. |
| Not verified | Yes | Another program may be answering in its place. |
| Incompatible | Yes | The service and the command have different versions, or the answer cannot be read. |
| Not checked | | The `omacus` command is missing or ended without a known answer, or another bar than Omarchy's own shows the widget. |

The app can differ in one case. If it is open while the service stops, it keeps the last known status and says "Not answering". The widget keeps nothing and says "Offline", like an app that is opened then.

## What it does

- **It asks every 60 seconds** by running `/usr/bin/omacus status --json`. Each call starts a program that takes up to a second or two of processor time, so it does not ask more often. It also asks when you point at it and the last call is more than 10 seconds old. It does not ask while the session is locked.
- **So a change can take a minute to show.** Point at the widget for a recent answer.
- It asks once for all monitors, and never twice at the same time. It ends a call after 15 seconds, and when you turn it off.
- **A click opens the app**, or brings its window to the front. If `omacus-desktop` is not installed, the tooltip says so and nothing opens.
- It never shows the ExOS host, credentials, requests or tasks, and cannot change anything in Omacus.

## Keyboard

Omarchy's bar does not take the keyboard. `/usr/share/omacus-shell/hyprland-shortcut.lua` has an example that opens the app with Super + Alt + O. Copy its last line into `~/.config/hypr/bindings.lua` to use it. Screen readers get the word, the explanation and the click.

-- An example, and nothing reads this file. To use the shortcut, copy the line below into
-- ~/.config/hypr/bindings.lua. Omarchy 4.6 does not use these keys itself.
--
-- It opens the Omacus app, or brings its window to the front. Without the package
-- omacus-desktop nothing happens.
o.bind("SUPER + ALT + O", "Omacus", { launch = "omacus-desktop", focus = "com.upmaru.omacus.app" })

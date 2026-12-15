# awesome-statusnotifier

StatusNotifierItem (D-Bus tray icon) support for the
[awesome](https://awesomewm.org) window manager.

Many applications (Electron, Qt, Chromium, libappindicator, KDE, ...) show
their tray icon over D-Bus with the
[StatusNotifierItem](https://www.freedesktop.org/wiki/Specifications/StatusNotifierItem/)
specification instead of the XEmbed protocol used by awesome's systray. This
module displays them in the systray, next to the XEmbed icons, without
`snixembed` or `xembedsniproxy`.

* Icons from the icon theme or from pixmaps, symbolic icons, attention icons
  and tooltips.
* Left click activates the item (or shows its menu when it has no action),
  middle click triggers its secondary action, scrolling is forwarded.
* Right click shows the item menu with `awful.menu` (following the `menu_*`
  theme variables), or as a native GTK 3 menu.
* awesome provides the `StatusNotifierWatcher` itself. When another program
  already does, that one is used instead.
* The items are kept across `awesome.restart()`.

## Requirements

* awesome git (v4.4 development version) with D-Bus support.
* To show the icons inside the systray, the systray `addon_area` property
  ([awesomeWM/awesome#4144](https://github.com/awesomeWM/awesome/pull/4144)).
  Without it, place `statusnotifier.widget` in your wibar yourself.
* GTK 3 and its GObject introspection data, only for the GTK menus.

## Installation

Clone it into your configuration directory:

```sh
git clone https://github.com/wooparadog/awesome-statusnotifier.git \
    ~/.config/awesome/statusnotifier
```

Then, in `rc.lua`, after creating the wibar:

```lua
require("statusnotifier").enable()
```

Stop `snixembed` or `xembedsniproxy` if they run, or each icon is displayed
twice.

## Options

```lua
require("statusnotifier").enable {
    -- Add the icons to wibox.widget.systray (default). With false, place
    -- require("statusnotifier").widget in your wibar yourself.
    systray = true,

    -- Also show the items with the Passive status (default).
    show_passive = true,

    -- How to show the menus: "awful" (default), "gtk", or false to let the
    -- applications show their own menu.
    menu = "awful",
}
```

`require("statusnotifier").disable()` removes the icons and releases
everything on the bus. `require("statusnotifier").refresh_icons()` reloads
the icons, for example after changing the icon theme.

## Theme variables

* `systray_icon_theme`: the icon theme (default: `icon_theme`, then the GTK
  icon theme, then `Adwaita`, with `hicolor` as the last fallback).
* `systray_symbolic_color`: the color of the symbolic icons (default:
  `fg_normal`).
* `systray_icon_spacing`: the space between the icons.
* `tooltip_*`: the tooltips.
* `menu_*` and `menu_fg_disabled`: the `awful.menu` menus. To make them look
  like GTK applications, use awesome's `gtk` theme or set them from
  `beautiful.gtk`:

  ```lua
  local gtk = require("beautiful.gtk").get_theme_variables()

  theme.menu_bg_normal    = gtk.menubar_bg_color
  theme.menu_fg_normal    = gtk.menubar_fg_color
  theme.menu_bg_focus     = gtk.selected_bg_color
  theme.menu_fg_focus     = gtk.selected_fg_color
  theme.menu_border_color = gtk.button_border_color
  theme.menu_font         = gtk.font_family .. " " .. gtk.font_size
  ```

## Custom menus

The menus are shown by the `request::menu` class signal of the items. To use
your own handler, pass `menu = false` and connect it:

```lua
local sni_item = require("statusnotifier.item")

sni_item.connect_signal("request::menu", function(item, context, hints)
    -- hints.layout is the menu, hints.coords where to show it.
    -- Call hints.menu:activate(id) when an entry is selected.
end)
```

See the documentation of the signal in `item.lua`, and `menu.lua` for an
example.

## Tests

The integration test runs with the test runner of an awesome build:

```sh
cd /path/to/awesome/build
../tests/run.sh -W /path/to/awesome-statusnotifier/tests/test-statusnotifier.lua
```

`luacheck .` checks the code.

## License

GNU General Public License version 2 or later, like awesome.

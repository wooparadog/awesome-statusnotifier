---------------------------------------------------------------------------
-- StatusNotifierItem (D-Bus tray icon) support for awesome.
--
-- Many applications (Electron, Qt, Chromium, libappindicator, KDE, ...)
-- export their tray icon and menu over D-Bus with the StatusNotifierItem
-- specification instead of the XEmbed protocol used by
-- `wibox.widget.systray`. This module displays them:
--
--    require("statusnotifier").enable()
--
-- By default, the icons are added to `wibox.widget.systray`, after the XEmbed
-- icons (this needs the systray `addon_area` property). They can also be
-- placed anywhere with `statusnotifier.widget`.
--
-- awesome then provides the `StatusNotifierWatcher` D-Bus service (both
-- `org.kde.StatusNotifierWatcher` and `org.freedesktop.StatusNotifierWatcher`),
-- so programs such as `snixembed` are not needed (and would display each icon
-- twice). When another program already provides it, that one is used instead.
--
-- * A left click activates the item. When the item has no such action, its
--   menu is shown instead.
-- * A middle click triggers the secondary action.
-- * A right click shows the item menu, with `awful.menu` by default (see
--   `statusnotifier.menu`), or as a native GTK menu (see
--   `statusnotifier.gtk_menu`).
-- * Scrolling is forwarded to the item.
--
-- The items registered with awesome are kept across `awesome.restart()`: they
-- are saved in `$XDG_RUNTIME_DIR` and adopted by the new instance, as are the
-- items owning a well-known `org.kde.StatusNotifierItem-*` name.
--
-- @author WooParadog
-- @copyright 2026 WooParadog
-- @module statusnotifier
---------------------------------------------------------------------------

-- The package name, so that the module can be installed under any name.
local pkg = ...

local wibox = require("wibox")
local beautiful = require("beautiful")
local gtimer = require("gears.timer")
local gcolor = require("gears.color")
local gstring = require("gears.string")
local gdebug = require("gears.debug")
local Pango = require("lgi").Pango

local capi = { mouse = mouse }

local module = {}

--- The color used for symbolic icons (`foo-symbolic`).
--
-- @beautiful beautiful.systray_symbolic_color
-- @tparam[opt=beautiful.fg_normal] color systray_symbolic_color

--- The icon theme used for the icons.
--
-- When not set, `beautiful.icon_theme` is used, then the GTK icon theme
-- (`gtk-icon-theme-name` in `$XDG_CONFIG_HOME/gtk-4.0/settings.ini`, then
-- in `$XDG_CONFIG_HOME/gtk-3.0/settings.ini`) and finally `Adwaita`. Icons
-- missing from the theme (and the themes it inherits) are looked up in the
-- `hicolor` theme.
--
-- The menu icons use this theme too.
--
-- @beautiful beautiful.systray_icon_theme
-- @tparam[opt=nil] string|nil systray_icon_theme

local host, icon = nil, nil
local show_passive = true
local in_systray = false

-- The widgets of the items.
local widgets = setmetatable({}, { __mode = "k" })

--- The layout containing the icons.
--
-- When `statusnotifier.enable` is called with `systray = false`, place it
-- anywhere in your wibar:
--
--    require("statusnotifier").enable { systray = false }
--
--    s.mywibox:setup {
--        ...,
--        require("statusnotifier").widget,
--    }
--
-- It is a `wibox.layout.fixed.horizontal` using
-- `beautiful.systray_icon_spacing`.
--
-- @field widget
module.widget = wibox.layout.fixed.horizontal()

-- Make sure the tooltip text is valid Pango markup.
local function sanitize_markup(text)
    if not text or text == "" then return nil end

    -- Qt rich text is commonly used by KDE applications.
    text = text:gsub("<[bB][rR]%s*/?>", "\n")

    local ok, res = pcall(Pango.parse_markup, text, -1, 0)

    if ok and res then return text end

    return gstring.xml_escape(text)
end

local function tooltip_markup(item)
    local tt = item.tooltip
    local title, text

    if tt then
        title = tt.title ~= "" and tt.title or nil
        text = tt.text ~= "" and tt.text or nil
    end

    title = title or (item.title ~= "" and item.title) or item.id

    if not title or title == "" then return nil end

    local ret = "<b>" .. gstring.xml_escape(title) .. "</b>"

    text = sanitize_markup(text)

    if text then
        ret = ret .. "\n" .. text
    end

    return ret
end

-- A minimal tooltip, using the `awful.tooltip` theme variables. It is shown
-- at the mouse pointer since the icons can move.
local tooltip = { timer = nil, wibox = nil, textbox = nil }

function tooltip.hide()
    if tooltip.timer then
        tooltip.timer:stop()
        tooltip.timer = nil
    end

    if tooltip.wibox then
        tooltip.wibox.visible = false
    end
end

function tooltip.show(item)
    local markup = tooltip_markup(item)

    if not markup then return end

    local dpi = beautiful.xresources.apply_dpi

    if not tooltip.wibox then
        tooltip.textbox = wibox.widget.textbox()
        tooltip.wibox = wibox {
            ontop  = true,
            type   = "tooltip",
            widget = wibox.container.margin(tooltip.textbox, dpi(5), dpi(5),
                                            dpi(3), dpi(3)),
        }
    end

    local w, tb = tooltip.wibox, tooltip.textbox
    tb.font = beautiful.tooltip_font or beautiful.font
    tb.markup = markup
    w.bg = beautiful.tooltip_bg or beautiful.bg_focus or "#ffcb60"
    w.fg = beautiful.tooltip_fg or beautiful.fg_focus or "#000000"
    w.border_width = beautiful.tooltip_border_width or 1
    w.border_color = beautiful.tooltip_border_color or beautiful.border_color_normal
        or beautiful.border_normal or "#ffcb60"
    w.opacity = beautiful.tooltip_opacity or 1
    w.shape = beautiful.tooltip_shape

    local coords = capi.mouse.coords()
    local s = capi.mouse.screen
    local tw, th = tb:get_preferred_size(s)
    tw, th = tw + dpi(10), th + dpi(6)

    local geo = s.geometry
    local gap = 20
    local x = math.max(geo.x, math.min(coords.x - tw / 2, geo.x + geo.width - tw))
    local y = coords.y + gap

    -- Display it above the pointer when the bar is at the bottom.
    if coords.y > geo.y + geo.height / 2 then
        y = coords.y - gap - th
    end

    w:geometry { x = math.floor(x), y = math.floor(y), width = tw, height = th }
    w.visible = true
end

local function schedule_tooltip(item)
    tooltip.hide()

    tooltip.timer = gtimer.start_new(0.5, function()
        tooltip.timer = nil
        tooltip.show(item)
        return false
    end)
end

-- Set the icon of the item, at the given size, on an imagebox.
local function set_icon(item, box, size)
    local ic = item:get_icon(size)

    -- Do not let the item disappear when it has no usable icon.
    if not ic then
        local path = icon.lookup("application-x-executable", nil, size)
            or icon.lookup("image-missing", nil, size)
        ic = path and { path = path, symbolic = icon.is_symbolic(path) }
    end

    if ic and ic.symbolic then
        local col = beautiful.systray_symbolic_color
            or beautiful.fg_normal
            or "#ffffff"
        box.stylesheet = icon.symbolic_stylesheet(
            (gcolor.to_rgba_string(col, "#ffffff")):sub(1, 7)
        )
    end

    box.image = ic and (ic.path or ic.surface) or nil
end

-- Reload the icon of an item widget.
local function update_widget(w)
    w._private.boxes = {}
    w:emit_signal("widget::layout_changed")
end

local function on_button(item, button)
    tooltip.hide()

    local c = capi.mouse.coords()

    if button == 1 then
        item:activate(c.x, c.y)
    elseif button == 2 then
        item:secondary_activate(c.x, c.y)
    elseif button == 3 then
        item:show_menu(c.x, c.y, 3)
    elseif button == 4 then
        item:scroll(-1, "vertical")
    elseif button == 5 then
        item:scroll(1, "vertical")
    elseif button == 6 then
        item:scroll(-1, "horizontal")
    elseif button == 7 then
        item:scroll(1, "horizontal")
    end
end

local function get_widget(item)
    local w = widgets[item]

    if w then return w end

    w = wibox.widget.base.make_widget(nil, nil, { enable_properties = true })
    w._private.boxes = {}

    -- The icons are square, as large as the systray (or the wibar) allows.
    function w:fit(_, width, height)
        local size = math.min(width, height)
        return size, size
    end

    -- The icon is loaded at the size it is displayed. Since the widget can be
    -- displayed at several sizes at once (in several wiboxes), there is an
    -- imagebox for each size.
    function w:layout(_, width, height)
        local size = math.max(math.ceil(math.min(width, height)), 16)
        local box = self._private.boxes[size]

        if not box then
            box = wibox.widget.imagebox()
            box.resize = true
            set_icon(item, box, size)
            self._private.boxes[size] = box
        end

        return { wibox.widget.base.place_widget_at(box, 0, 0, width, height) }
    end

    w:connect_signal("button::press", function(_, _, _, button)
        on_button(item, button)
    end)
    w:connect_signal("mouse::enter", function() schedule_tooltip(item) end)
    w:connect_signal("mouse::leave", tooltip.hide)

    widgets[item] = w

    return w
end

local function update_items()
    local children = {}

    for _, item in ipairs(host and host.get_items() or {}) do
        if show_passive or item.status ~= "Passive" then
            table.insert(children, get_widget(item))
        end
    end

    module.widget.spacing = beautiful.systray_icon_spacing or 0
    module.widget:set_children(children)
end

local function set_menu(menu)
    local default_menu = require(pkg .. ".menu")
    local sni_item = require(pkg .. ".item")
    local gtk_menu = require(pkg .. ".gtk_menu")

    gtk_menu.disable()
    sni_item.disconnect_signal("request::menu", default_menu.default)

    if menu == "gtk" then
        sni_item.connect_signal("request::menu", default_menu.default)
        if not gtk_menu.enable() then
            gdebug.print_warning("statusnotifier: GTK 3 is not available, "
                .. "using awful.menu for the menus")
        end
    elseif menu ~= false then
        sni_item.connect_signal("request::menu", default_menu.default)
    end
end

local function add_to_systray()
    local systray = wibox.widget.systray

    if not systray.get_addon_area then
        gdebug.print_warning("statusnotifier: this awesome version has no "
            .. "systray addon_area, place statusnotifier.widget in your "
            .. "wibar instead")
        return
    end

    local area = systray():get_addon_area()

    for _, child in ipairs(area:get_children()) do
        if child == module.widget then return end
    end

    area:add(module.widget)
    in_systray = true
end

local function remove_from_systray()
    if not in_systray then return end

    wibox.widget.systray():get_addon_area():remove_widgets(module.widget)
    in_systray = false
end

--- Start displaying the StatusNotifierItems.
--
-- Calling it again changes the options.
--
-- @tparam[opt={}] table args
-- @tparam[opt=true] boolean args.systray Add the icons to
--  `wibox.widget.systray`. Otherwise, place `statusnotifier.widget` yourself.
-- @tparam[opt=true] boolean args.show_passive Also display the items with the
--  `Passive` status (the ones which don't need the user's attention).
-- @tparam[opt="awful"] string|boolean args.menu How to display the menus:
--  `"awful"` (`statusnotifier.menu`), `"gtk"` (`statusnotifier.gtk_menu`), or
--  `false` to ask the applications to display their own menu.
-- @staticfct statusnotifier.enable
-- @noreturn
function module.enable(args)
    args = args or {}

    show_passive = args.show_passive ~= false
    set_menu(args.menu == nil and "awful" or args.menu)

    if args.systray == false then
        remove_from_systray()
    else
        add_to_systray()
    end

    if not host then
        host = require(pkg .. ".host")
        icon = require(pkg .. ".icon")

        host:connect_signal("item::added", update_items)

        host:connect_signal("item::removed", function(_, item)
            if widgets[item] then
                widgets[item] = nil
                tooltip.hide()
            end

            update_items()
        end)

        host:connect_signal("item::updated", function(_, item)
            local w = widgets[item]

            if w then
                update_widget(w)
            end

            update_items()
        end)
    end

    host.start()
    update_items()
end

--- Stop displaying the StatusNotifierItems and release everything on the bus.
--
-- @staticfct statusnotifier.disable
-- @noreturn
function module.disable()
    if not host then return end

    tooltip.hide()
    host.stop()
    update_items()
    remove_from_systray()
end

--- Get the StatusNotifierItems.
--
-- @staticfct statusnotifier.get_items
-- @treturn table A list of `statusnotifier.item`.
function module.get_items()
    return host and host.get_items() or {}
end

--- Reload the icons (for example after changing the icon theme).
--
-- @staticfct statusnotifier.refresh_icons
-- @usebeautiful beautiful.systray_icon_theme
-- @noreturn
function module.refresh_icons()
    if not host then return end

    icon.clear_cache()

    -- Also clear the hidden (Passive) items, they may be shown later.
    for _, item in ipairs(host.get_items()) do
        item:_clear_icon_cache()
    end

    for _, w in pairs(widgets) do
        update_widget(w)
    end

    update_items()
end

return module

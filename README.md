# DotFiles

  Each machine gets its own folder:
   `Tera/` and `Lua/`,

## Tera

- `home/.config/`: selected active files mirroring `~/.config/`.
- `assets/`: desktop wallpapers and font files used by the setup.
- `system/sddm/`: installed `iz-ember` login theme and selector config from
  `/etc/sddm.conf.d/10-theme.conf`.

### Captured configuration

- Hyprland Lua config and helper modules, Hyprlock, Hyprpaper, Hyprsunset
  (started by its packaged `hyprsunset.service` user unit), and media status
  script.
- Kitty, btop, Fish, and Fastfetch config, including referenced theme files
  and logo.
- xsettingsd, Flameshot, and Satty settings.
- Wallpapers, Iceland and JetBrains Mono fonts, and the custom SDDM theme.

### Tailscale

The network panel's Tailscale section needs `tailscale` and `jq`. Run
`sudo tailscale set --operator=$USER --accept-dns=false` once so the panel can
control it without a password; MagicDNS stays off because it clashes with PIA's DNS.

### Quickshell tray

The arrow under the tray opens an overflow popout. Click **Edit** in it, then
click icons to move them between the bar and the popout (middle-click also
works). Hidden icons are saved to `~/.config/quickshell/tray.ini`, which is not
captured here. The Night Light pause button only shows while the
`hyprsunset.conf` schedule is filtering, or while it is paused.

### Machine-specific notes

display modes until you add monitor blocks based on `hyprctl monitors`. Several
files contain `/home/tera` paths. Hyprpaper/Hyprlock point under
`/home/tera/Pictures/`. Copies are also preserved in `Tera/assets/`; those
wallpaper paths have not been rewritten.

Fish sources CachyOS's installed config at
`/usr/share/cachyos-fish-config/cachyos-config.fish`.

## Lua

`Lua/` active configuration, dependencies and login theme. 
Its Quickshell setup keeps the laptop's Bluetooth, Wi-Fi, battery
and per-monitor controls, with the notification centre and popups on the right.
See [Lua's snapshot notes](Lua/README.md) for paths, dependencies and exclusions.

## License and third-party assets

The root [LICENSE](LICENSE) applies only to the original configuration,
scripts, and documentation written by Tera. It does not apply to bundled
third-party assets. I do not own the images included with these dot
files; their rights remain with their respective creators or rights holders.
See [ASSETS.md](ASSETS.md) for known credits and source terms. The repository
license does not grant permission to reuse those assets.

{ machine, ... }:

{
  homebrew = {
    brews = [
      "exercism"
      "ferium"
      "golangci-lint"
    ];
    casks = [
      "claude"
      "eqmac"
      "gimp"
      "marginnote"
      "modrinth"
      "moonlight"
      "prismlauncher"
      "private-internet-access"
      "steam"
      "transmit"
      "zoom"
    ];

    # shared/darwin.nix force-empties masApps when appStore = false, so these
    # never apply on a machine without a signed-in App Store account.
    masApps = {
      iMovie = 408981434;
      "Logic Pro" = 634148309;
      "Steam Link" = 1246969117;
    };
  };

  users.users.${machine.username}.description = "Han-Tyumi";

  # Remote access over Tailscale: Screen Sharing for the desktop (including
  # admin and privacy prompts and the login window), and Remote Login for SSH,
  # which on macOS 26 also unlocks FileVault after a restart. `enable` persists
  # across reboots; `bootstrap` starts the daemon now and fails harmlessly when
  # it is already loaded.
  system.activationScripts.postActivation.text = ''
    launchctl enable system/com.apple.screensharing
    launchctl bootstrap system /System/Library/LaunchDaemons/com.apple.screensharing.plist 2>/dev/null || true
    launchctl enable system/com.openssh.sshd
    launchctl bootstrap system /System/Library/LaunchDaemons/ssh.plist 2>/dev/null || true
  '';

  system.defaults.dock = {
    # Grouped by purpose, with the most used apps toward the center.
    persistent-apps = [
      { app = "/System/Applications/Apps.app"; }
      { app = "/System/Applications/Reminders.app"; }
      { app = "/System/Applications/Notes.app"; }
      { app = "/System/Applications/Calendar.app"; }
      { app = "/Applications/Ghostty.app"; }
      { app = "/Applications/Zed.app"; }
      { app = "/Applications/Claude.app"; }
      { app = "/System/Applications/Messages.app"; }
      { app = "/System/Applications/Maps.app"; }
      { app = "/Applications/Bitwarden.app"; }
      { app = "/System/Applications/System Settings.app"; }
    ];
    persistent-others = [ "/Users/${machine.username}/Downloads" ];
  };
}

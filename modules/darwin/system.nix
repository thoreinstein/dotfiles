_:
let
  off = { enabled = false; };
  on = { enabled = true; };
  offKeys = parameters: off // { value = { type = "standard"; inherit parameters; }; };
in
{
  system = {
    defaults = {
      NSGlobalDomain = {
        AppleFontSmoothing = 1;
        AppleICUForce24HourTime = true;
        AppleInterfaceStyleSwitchesAutomatically = true;
        AppleKeyboardUIMode = 3;
        AppleMeasurementUnits = "Inches";
        ApplePressAndHoldEnabled = false;
        AppleShowAllExtensions = true;
        AppleShowScrollBars = "Automatic";
        AppleTemperatureUnit = "Celsius";
        InitialKeyRepeat = 12;
        KeyRepeat = 1;
        NSAutomaticDashSubstitutionEnabled = false;
        NSAutomaticQuoteSubstitutionEnabled = false;
        NSNavPanelExpandedStateForSaveMode = true;
        NSNavPanelExpandedStateForSaveMode2 = true;
        NSTableViewDefaultSizeMode = 3;
        PMPrintingExpandedStateForPrint = true;
        PMPrintingExpandedStateForPrint2 = true;
        "com.apple.trackpad.scaling" = 1.0;
      };
      ".GlobalPreferences"."com.apple.mouse.scaling" = 1.5;
      dock = {
        autohide = true;
        magnification = true;
        minimize-to-application = true;
        mru-spaces = false;
        orientation = "left";
        show-recents = false;
        static-only = true;
        tilesize = 79;
        wvous-bl-corner = 2; # Mission Control
        wvous-br-corner = 4; # Desktop
      };
      finder = {
        AppleShowAllExtensions = true;
        FXEnableExtensionChangeWarning = false;
        FXPreferredViewStyle = "Nlsv";
        QuitMenuItem = true;
      };
      menuExtraClock = {
        ShowDate = 0;
        ShowDayOfWeek = true;
      };
      WindowManager.EnableTiledWindowMargins = false;
      CustomUserPreferences = {
        "com.apple.finder" = {
          FXPreferredGroupBy = "Kind";
          DesktopViewSettings = {
            GroupBy = "Kind";
            IconViewSettings = {
              arrangeBy = "name";
              axTextSize = 14;
              backgroundColorBlue = 1;
              backgroundColorGreen = 1;
              backgroundColorRed = 1;
              backgroundType = 0;
              gridOffsetX = 0;
              gridOffsetY = 0;
              gridSpacing = 100;
              iconSize = 128;
              labelOnBottom = true;
              showIconPreview = false;
              showItemInfo = false;
              textSize = 14;
              viewOptionsVersion = 1;
            };
          };
        };
        # Written as a whole: a shortcut changed in System Settings and not listed here is reset on
        # switch. Takes effect after logging out and in.
        "com.apple.symbolichotkeys".AppleSymbolicHotKeys = {
          # Accessibility: zoom, invert colors, contrast
          "15" = off;
          "16" = off;
          "17" = off;
          "18" = off;
          "19" = off;
          "20" = off;
          "21" = off;
          "22" = off;
          "23" = off;
          "24" = off;
          "25" = off;
          "26" = off;
          # Input source: previous, next
          "60" = offKeys [ 32 49 262144 ];
          "61" = offKeys [ 32 49 786432 ];
          # Spotlight: search, Finder window
          "64" = offKeys [ 32 49 1048576 ];
          "65" = offKeys [ 32 49 1572864 ];
          # Mission Control: move a space left, right
          "79" = on;
          "80" = on;
          "81" = on;
          "82" = on;
          # Dictation
          "164" = offKeys [ 65535 65535 0 ];
        };
      };
    };
    keyboard = {
      enableKeyMapping = true;
      remapCapsLockToControl = true;
    };
  };
}

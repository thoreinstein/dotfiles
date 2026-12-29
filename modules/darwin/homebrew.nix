_: {
  homebrew = {
    enable = true;
    onActivation = {
      cleanup = "zap";
      autoUpdate = true;
      upgrade = true;
    };

    # ──────────────────────────────────────────────
    # Formulae
    # ──────────────────────────────────────────────
    brews = [
      "engram"
      "media-control"
    ];

    # ──────────────────────────────────────────────
    # Casks (GUI apps + fonts)
    # ──────────────────────────────────────────────
    casks = [
      "claude"
      "claude-duet"
      "docker-desktop"
      "finicky"
      "ghostty"
      "google-gemini"
      "obsidian"
      "raycast"
      # Cask, not nixpkgs: Raycast can't see apps in /nix/store, so its Shottr extension fails.
      "shottr"
      "utm"
    ];
  };
}

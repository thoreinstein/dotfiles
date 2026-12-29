{ inputs, pkgs, ... }:
{
  # wb: ticket-to-worktree workflow CLI (github.com/thoreinstein/workbench).
  # To try a change before it is pushed, build to ~/go/bin/wb, which comes
  # first on PATH; delete it afterwards.
  home.packages = [ inputs.workbench.packages.${pkgs.stdenv.hostPlatform.system}.default ];
}

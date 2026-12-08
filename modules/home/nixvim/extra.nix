{ pkgs, ... }:
{
  programs.nixvim = {
    extraPlugins = with pkgs.vimPlugins; [
      nvim-scrollbar
    ];

    extraConfigLua = ''
      -- Scrollbar
      require("scrollbar").setup({
        marks = {
          Search = { highlight = { fg = "#ff9e64" } },
          Error = { highlight = { fg = "#db4b4b" } },
          Warn = { highlight = { fg = "#e0af68" } },
          Info = { highlight = { fg = "#0db9d7" } },
          Hint = { highlight = { fg = "#1abc9c" } },
          Misc = { highlight = { fg = "#9d7cd8" } },
        },
        providers = {
          cursor = true,
          diagnostic = true,
          gitsigns = true,
          search = false,
        },
        scrollbar = {
          visibility = "active",
          thumb = { blend = 0 },
        },
      })
    '';
  };
}

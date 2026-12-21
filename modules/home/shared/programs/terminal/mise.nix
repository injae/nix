{ pkgs, ... }:
{
  programs.mise = {
    enable = true;
    enableZshIntegration = true;
  };

  # Editors get PATH from a non-interactive login shell, which never runs
  # `mise activate`; shims resolve the mise.toml version from the cwd instead.
  # .zprofile, not sessionPath: sessionPath appends, and macOS path_helper in
  # /etc/zprofile reorders PATH set earlier in .zshenv.
  programs.zsh.profileExtra = ''
    export PATH="$HOME/.local/share/mise/shims:$PATH"
  '';
}

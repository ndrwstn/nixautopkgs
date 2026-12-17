# OpenCode Desktop — source-build preferred, binary fallback via desktop-routing.json.
{ pkgs
, system
, opencodeInput
}:

let
  desktopRouting = builtins.fromJSON (builtins.readFile ./desktop-routing.json);
  route = desktopRouting.${system}
    or (throw "opencode-desktop routing: unsupported system ${system}");

  upstreamBuild = opencodeInput.packages.${system}.desktop;
  desktopBin = import ./desktop-bin.nix {
    inherit pkgs system;
  };
in
{
  opencode-desktop-build = upstreamBuild;
  opencode-desktop-bin = desktopBin;

  opencode-desktop =
    if route == "build" then
      upstreamBuild
    else if route == "bin" then
      desktopBin
    else
      throw "opencode-desktop routing: invalid route `${toString route}` for ${system}";
}

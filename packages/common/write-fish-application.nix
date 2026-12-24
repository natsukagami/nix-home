# A Fish counterpart to nixpkgs' `writeShellApplication`.
#
# Built on `writers.writeFishBin`, which already provides the
# `#!fish --no-config` shebang, a `fish --no-execute` syntax check at build
# time and `meta.mainProgram`. This adds the `writeShellApplication`-style
# interface on top, so scripts don't have to set up their own environment.
#
# Arguments:
#   name           Executable name; installed as $out/bin/<name>.
#   text           Fish source of the script (without shebang).
#   runtimeInputs  Packages whose bin/ directories are prepended to PATH.
#   runtimeEnv     Attrset of extra variables exported at startup.
#   inheritPath    Keep the caller's PATH after runtimeInputs (default true);
#                  set to false for a fully hermetic PATH.
#
# Example:
#   pkgs.writeFishApplication {
#     name = "hello";
#     runtimeInputs = [ pkgs.hello ];
#     text = ''
#       hello --greeting "$argv[1]"
#     '';
#   }
{ lib, writers }:
{
  name,
  text,
  runtimeInputs ? [ ],
  runtimeEnv ? { },
  inheritPath ? true,
}:
let
  # Quote a string as a single Fish argument (inside '...' Fish only treats
  # \\ and \' as escapes).
  escapeFishArg = s: "'${lib.replaceStrings [ "\\" "'" ] [ "\\\\" "\\'" ] s}'";

  pathEntries =
    map (p: escapeFishArg "${lib.getBin p}/bin") runtimeInputs
    ++ lib.optional inheritPath "$PATH";

  pathPrelude = lib.optionalString (runtimeInputs != [ ] || !inheritPath) ''
    set -gx PATH ${lib.concatStringsSep " " pathEntries}
  '';

  envPrelude = lib.concatStrings (
    lib.mapAttrsToList (k: v: ''
      set -gx ${k} ${escapeFishArg (toString v)}
    '') runtimeEnv
  );
in
writers.writeFishBin name (pathPrelude + envPrelude + text)

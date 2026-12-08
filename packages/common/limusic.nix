{
  lib,
  stdenv,
  fetchFromGitHub,
  fetchurl,
  rustPlatform,
  cargo-tauri,
  fetchPnpmDeps,
  pnpm_10,
  pnpmConfigHook,
  nodejs_22,
  pkg-config,
  wrapGAppsHook3,
  dbus,
  dconf,
  glib-networking,
  gsettings-desktop-schemas,
  gst_all_1,
  gtk3,
  libayatana-appindicator,
  librsvg,
  libsoup_3,
  mpv-unwrapped,
  openssl,
  sqlite,
  webkitgtk_4_1,
  zlib,
}:

let
  # Prebuilt V8 static library required by v8 = 130.0.7 (pulled in by rustypipe-botguard / deno_core).
  rustyV8Version = "130.0.7";
  rustyV8Hashes = {
    x86_64-linux = "sha256-pkdsuU6bAkcIHEZUJOt5PXdzK424CEgTLXjLtQ80t10=";
  };
  rustyV8Archive = fetchurl {
    url = "https://github.com/denoland/rusty_v8/releases/download/v${rustyV8Version}/librusty_v8_release_${stdenv.hostPlatform.rust.rustcTarget}.a.gz";
    hash =
      rustyV8Hashes.${stdenv.hostPlatform.system}
        or (throw "limusic: unsupported system ${stdenv.hostPlatform.system} for rusty_v8");
  };

  # MeCab IPADIC dictionary tarball required by lindera-ipadic = 0.30.0 build.rs (romanized lyrics).
  mecabIpadic = fetchurl {
    url = "https://github.com/lindera-morphology/mecab-ipadic/archive/refs/tags/2.7.0-20070801.tar.gz";
    hash = "sha256-CZ5G6A1V58DWkGeDr/cTdI4a6Q9Gxe+W7BU7vwm/VVA=";
  };
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "limusic";
  version = "1.5.0";

  src = fetchFromGitHub {
    owner = "SimoHypers";
    repo = "limusic";
    tag = "v${finalAttrs.version}";
    hash = "sha256-JXLVDMdPg0joisjhmv9CRclWCvV7K0AMq1Soc/PQxZQ=";
  };

  cargoHash = "sha256-cERfMh18Cfvd1XomtkdPXlpcyDGik2PB8z7LI97LlEc=";

  pnpmRoot = "ui";
  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    sourceRoot = "${finalAttrs.src.name}/ui";
    pnpm = pnpm_10;
    fetcherVersion = 5;
    hash = "sha256-0CYqjEWQwwAwHbqCWlAuwP/g+gEOFwzEsXUp29oP9uE=";
  };

  # lindera-ipadic 0.30.0's build.rs tries to download mecab-ipadic at compile time.
  # Point it directly at our prefetched tarball in the Nix store.
  prePatch = ''
    substituteInPlace "$cargoDepsCopy"/*/lindera-ipadic-[0-9]*/build.rs \
      --replace-fail \
        'let source_path_for_build = Path::new(&build_dir).join(file_name);' \
        'let source_path_for_build = Path::new("${mecabIpadic}").to_path_buf();'
    for f in "$cargoDepsCopy"/*/lindera-ipadic-[0-9]*/.cargo-checksum.json; do
      sed -i 's/"files":[[:space:]]*{[^}]*}/"files":{}/' "$f"
    done
  '';

  env = {
    RUSTY_V8_ARCHIVE = rustyV8Archive;
  };

  nativeBuildInputs = [
    cargo-tauri.hook
    nodejs_22
    pnpm_10
    pnpmConfigHook
    pkg-config
    wrapGAppsHook3
  ];

  buildInputs = [
    dbus
    dconf.lib
    glib-networking
    gsettings-desktop-schemas
    gst_all_1.gstreamer
    gst_all_1.gst-plugins-base
    gst_all_1.gst-plugins-good
    gst_all_1.gst-plugins-bad
    gst_all_1.gst-libav
    gtk3
    libayatana-appindicator
    librsvg
    libsoup_3
    mpv-unwrapped
    openssl
    sqlite
    webkitgtk_4_1
    zlib
  ];

  preBuild = ''
    pnpm --dir ui run prepare
    pnpm --dir ui run build
  '';

  tauriBuildFlags = [
    "--config"
    ''{"build":{"beforeBuildCommand":""},"bundle":{"createUpdaterArtifacts":false}}''
  ];

  # Avoid compiling a second debug/test build of the entire workspace (including V8 and IPADIC)
  # and running tests that touch audio/GUI subsystems in the sandbox.
  doCheck = false;

  meta = {
    description = "Feature rich, native desktop YouTube Music client";
    homepage = "https://github.com/SimoHypers/limusic";
    changelog = "https://github.com/SimoHypers/limusic/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.gpl3Plus;
    mainProgram = "limusic-app";
    platforms = [ "x86_64-linux" ];
  };
})

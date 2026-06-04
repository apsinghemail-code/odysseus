# Odysseus package builders.
#
# Exposes:
#   mkRuntimeLibs     pkgs                 -> shared C/C++ libs pip wheels load at runtime
#   mkPythonEnv       pkgs extraPyPkgs     -> the app's Python environment
#   mkOdysseusPackage pkgs src extraPyPkgs -> the bundled app derivation
#   mkContainer       pkgs odysseusPackage -> a layered OCI image of it
let
  # Shared libs needed by pip-installed native wheels (onnxruntime / fastembed).
  mkRuntimeLibs =
    pkgs: with pkgs; [
      stdenv.cc.cc.lib # libstdc++.so.6, libgomp.so.1 (onnxruntime / fastembed)
      zlib
      openssl
      libffi
      bzip2
      xz
      sqlite
      ncurses
      readline
    ];

  # The app's Python environment.
  #
  # The default package set is parsed from requirements.txt (the single source
  # of truth) so the Nix env can't drift from the declared deps. `requirements`
  # names are normalised to nixpkgs attrs, with a small override layer for the
  # few places the Nix env must differ from the pip/Docker path.
  #
  # `extraPythonPackages` is a withPackages-style function (ps: [ ... ]) merged
  # on top, so consumers can add deps the Cookbook would otherwise pip-install —
  # which fails on the read-only Nix store. Defaults to no extras.
  mkPythonEnv =
    pkgs: extraPythonPackages:
    let
      lib = pkgs.lib;
      # requirements name -> nixpkgs python3Packages attr, where they differ.
      reqRenames = {
        # The bundled odysseus-chroma needs the full ChromaDB server; the
        # HTTP-only client used by the Docker path isn't packaged in nixpkgs.
        "chromadb-client" = "chromadb";
      };
      # nixpkgs attr names parsed from requirements.txt: drop comments / blanks,
      # strip version specifiers and extras, normalise (lowercase, _/. -> -).
      reqNames =
        let
          nameOf =
            line:
            let
              noComment = builtins.head (lib.splitString "#" line);
              m = builtins.match "[[:space:]]*([A-Za-z0-9][A-Za-z0-9._-]*).*" noComment;
            in
            if m == null then null else builtins.head m;
          normalise = n: reqRenames.${n} or (lib.replaceStrings [ "_" "." ] [ "-" "-" ] (lib.toLower n));
          lines = lib.splitString "\n" (builtins.readFile ../requirements.txt);
        in
        lib.unique (map normalise (lib.filter (n: n != null) (map nameOf lines)));
      # Deps the native app needs that requirements.txt doesn't declare (the
      # Docker/pip path doesn't need them): libmagic-backed MIME detection, and
      # pillow for the qrcode[pil] extra (the extras spec is stripped above).
      extraDefault = ps: [
        ps.python-magic
        ps.pillow
      ];
    in
    (pkgs.python3.override {
      packageOverrides = pyself: pysuper: {
        niquests = pysuper.niquests.overridePythonAttrs (old: {
          doCheck = !pkgs.stdenv.isDarwin;
        });
        # caldav's test suite fails on Darwin (notably under nixos-unstable,
        # which consumers pull in via inputs.nixpkgs.follows). Skip its
        # checks there; they pass on Linux / the pinned nixpkgs.
        caldav = pysuper.caldav.overridePythonAttrs (old: {
          doCheck = !pkgs.stdenv.isDarwin;
          doInstallCheck = !pkgs.stdenv.isDarwin;
        });
      };
    }).withPackages
      (ps: (map (n: ps.${n}) reqNames) ++ extraDefault ps ++ extraPythonPackages ps);

  # The odysseus package. Bundles the Python env (+ any extras) and wraps the
  # uvicorn / setup / chroma entrypoints. `src` is the repo root (passed by the
  # flake so the path resolves correctly from nested module files).
  mkOdysseusPackage =
    pkgs: src: extraPythonPackages:
    let
      pythonEnv = mkPythonEnv pkgs extraPythonPackages;
      # Single source of truth for the version: core/constants.py's APP_VERSION
      # (the value the app serves at /version), parsed at eval time.
      versionLine = pkgs.lib.findFirst (l: pkgs.lib.hasPrefix "APP_VERSION" l) "" (
        pkgs.lib.splitString "\n" (builtins.readFile (src + "/core/constants.py"))
      );
      version = builtins.head (
        builtins.match ''APP_VERSION[[:space:]]*=[[:space:]]*"([^"]+)".*'' versionLine
      );
    in
    pkgs.stdenv.mkDerivation {
      pname = "odysseus";
      inherit version;
      src = pkgs.lib.cleanSource src;

      nativeBuildInputs = [ pkgs.makeWrapper ];

      dontBuild = true;
      dontConfigure = true;

      installPhase = ''
        mkdir -p $out/share/odysseus
        cp -r . $out/share/odysseus/

        mkdir -p $out/bin
        makeWrapper ${pythonEnv}/bin/uvicorn $out/bin/odysseus \
          --set PYTHONUNBUFFERED "1" \
          --set PYTHONPATH "$out/share/odysseus" \
          --set-default ODYSSEUS_DATA_DIR "$out/share/odysseus/data" \
          --add-flags "app:app"

        makeWrapper ${pythonEnv}/bin/python $out/bin/odysseus-setup \
          --set PYTHONPATH "$out/share/odysseus" \
          --set-default ODYSSEUS_DATA_DIR "$out/share/odysseus/data" \
          --add-flags "$out/share/odysseus/setup.py"

        # ChromaDB server CLI (from chromadb in pythonEnv) so the service
        # modules can run the vector DB the app connects to over HTTP.
        makeWrapper ${pythonEnv}/bin/chroma $out/bin/odysseus-chroma
      '';
    };

  mkContainer =
    pkgs: odysseusPackage:
    pkgs.dockerTools.buildLayeredImage {
      name = "odysseus";
      tag = "latest";
      contents = [ odysseusPackage ];
      config = {
        Entrypoint = [ "${odysseusPackage}/bin/odysseus" ];
        Env = [
          "ODYSSEUS_DATA_DIR=/var/lib/odysseus/data"
          "PYTHONUNBUFFERED=1"
        ];
        ExposedPorts = {
          "7000/tcp" = { };
        };
        WorkingDir = "/var/lib/odysseus";
      };
      extraCommands = ''
        mkdir -p var/lib/odysseus/data
      '';
    };
in
{
  inherit
    mkRuntimeLibs
    mkPythonEnv
    mkOdysseusPackage
    mkContainer
    ;
}

{
  mkKdeDerivation,
  python3,
  libxml2,
  qtsvg,
  pkgsBuildBuild,
  buildPackages,
  extra-cmake-modules,
  stdenv,
}:
# breeze-icons compiles helper tools (qrcAlias, generate-symbolic-dark) with
# the HOST compiler and runs them immediately in the same cmake phase. In a
# cross build, those HOST binaries may not be executable on the build
# machine. The package's output (an SVG icon theme plus .rcc files) is
# architecture-independent, so use the BUILD-platform derivation directly
# instead of trying to make the HOST-compiled helpers runnable.
# No circular evaluation: pkgsBuildBuild.kdePackages.breeze-icons evaluates
# with buildPlatform == hostPlatform and takes the mkKdeDerivation branch.
if (stdenv.isIntraISACross or false) || !stdenv.buildPlatform.canExecute stdenv.hostPlatform
then
  let
    native = pkgsBuildBuild.kdePackages.breeze-icons;
  in
  native
  // {
    # The same files, but propagating the host's Qt: as a buildInput the native
    # dev output drags the build platform's qtbase in behind the host's, and
    # qtbase's setup hook refuses two of them (kiconthemes).
    dev = buildPackages.runCommand "breeze-icons-${native.version}-dev" { } ''
      mkdir -p $out/nix-support
      for f in ${native.dev}/*; do
        [ "$(basename "$f")" = nix-support ] || ln -s "$f" $out/
      done
      echo "${extra-cmake-modules} ${qtsvg.dev} ${native.out}" > $out/nix-support/propagated-build-inputs
    '';
  }
else
  mkKdeDerivation {
    pname = "breeze-icons";

    extraNativeBuildInputs = [
      (python3.withPackages (ps: [ ps.lxml ]))
      libxml2
    ];

    # This package contains an SVG icon theme and an API forcing its use
    extraPropagatedBuildInputs = [
      qtsvg
    ];

    # lots of icons, takes forever, does absolutely nothing
    dontStrip = true;

    # known upstream issue: https://invent.kde.org/frameworks/breeze-icons/-/commit/135e59fb4395c1779a52ab113cc70f7baa53fd5d
    dontCheckForBrokenSymlinks = true;
  }

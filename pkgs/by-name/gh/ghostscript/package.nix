{
  config,
  stdenv,
  lib,
  fetchurl,
  fetchpatch2,
  pkg-config,
  zlib,
  expat,
  openssl,
  autoconf,
  libjpeg,
  libpng,
  libtiff,
  freetype,
  fontconfig,
  libpaper,
  jbig2dec,
  libiconv,
  ijs,
  lcms2,
  callPackage,
  bash,
  buildPackages,
  openjpeg,
  fixDarwinDylibNames,
  cupsSupport ? config.ghostscript.cups or (!stdenv.hostPlatform.isDarwin),
  cups,
  x11Support ? cupsSupport,
  libice,
  libx11,
  libxext,
  libxt,
  dynamicDrivers ? true,

  # for passthru.tests
  graphicsmagick,
  imagemagick,
  libspectre,
  lilypond,
  pstoedit,
  python3,
}:

let
  fonts = stdenv.mkDerivation {
    name = "ghostscript-fonts";

    srcs = [
      (fetchurl {
        url = "mirror://sourceforge/gs-fonts/ghostscript-fonts-std-8.11.tar.gz";
        hash = "sha256-DrbzVhGfLkmyVjIQhS4X9X+dzFdV81Cmmkag1kGgxAE=";
      })
      (fetchurl {
        url = "mirror://gnu/ghostscript/gnu-gs-fonts-other-6.0.tar.gz";
        hash = "sha256-gUbMzEaZ/p2rhBRGvdFwOfR2nJA+zrVECRiLkgdUqrM=";
      })
      # ... add other fonts here
    ];

    installPhase = ''
      mkdir "$out"
      mv -v * "$out/"
    '';
  };

in
stdenv.mkDerivation (finalAttrs: {
  pname = "ghostscript${lib.optionalString x11Support "-with-X"}";
  version = "10.08.1";

  src = fetchurl {
    url = "https://github.com/ArtifexSoftware/ghostpdl-downloads/releases/download/gs${
      lib.replaceStrings [ "." ] [ "" ] finalAttrs.version
    }/ghostscript-${finalAttrs.version}.tar.xz";
    hash = "sha256-0P0AWxxL3v3H9IEMlEhUR1V5zQ1k39tKykUgPYdE7Kg=";
  };

  patches = [
    ./urw-font-files.patch
    ./doc-no-ref.diff

    # Support SOURCE_DATE_EPOCH for reproducible builds
    (fetchpatch2 {
      url = "https://salsa.debian.org/debian/ghostscript/-/raw/01e895fea033cc35054d1b68010de9818fa4a8fc/debian/patches/2010_add_build_timestamp_setting.patch";
      hash = "sha256-XTKkFKzMR2QpcS1YqoxzJnyuGk/l/Y2jdevsmbMtCXA=";
    })
  ];

  outputs = [
    "out"
    "man"
    "doc"
    "fonts"
  ];

  enableParallelBuilding = true;

  depsBuildBuild = [
    buildPackages.stdenv.cc
  ]
  ++ lib.optionals (stdenv.hostPlatform != stdenv.buildPlatform) [
    # genarch and echogs are buildPlatform aux tools (compiled with
    # CCAUX=$CC_FOR_BUILD, set in preConfigure), but base/unix-aux.mak links
    # them with the project-wide LDFLAGS, which include -lpaper from the
    # hostPlatform buildInputs below. The buildPlatform compiler has no
    # hostPlatform -L paths, so the link fails:
    #
    #   ld.bfd: cannot find -lpaper: No such file or directory
    #   make[2]: *** [base/unix-aux.mak:68: soobj/aux/genarch] Error 1
    #
    # Supply buildPlatform copies of everything the aux compiles reference.
    # This is not only inherited link flags: base/unix-aux.mak also compiles
    # gp_unix.c, ghostscript's platform layer, which #includes
    # fontconfig/fontconfig.h -- so headers are needed as well, and these are
    # real dependencies of real buildPlatform programs rather than stray flags.
    # The set mirrors the aux link line (-lpaper -ltiff -lfontconfig -lfreetype
    # -lopenjp2 -lz).
    buildPackages.libpaper
    buildPackages.fontconfig
    buildPackages.freetype
    buildPackages.libtiff
    buildPackages.openjpeg
    buildPackages.zlib
  ];

  nativeBuildInputs = [
    pkg-config
    autoconf
    zlib
  ]
  ++ lib.optional cupsSupport cups
  ++ lib.optional stdenv.hostPlatform.isDarwin fixDarwinDylibNames;

  buildInputs = [
    zlib
    expat
    openssl
    libjpeg
    libpng
    libtiff
    freetype
    fontconfig
    libpaper
    jbig2dec
    libiconv
    ijs
    lcms2
    bash
    openjpeg
  ]
  ++ lib.optionals x11Support [
    libice
    libx11
    libxext
    libxt
  ]
  ++ lib.optional cupsSupport cups;

  preConfigure = ''
    # https://ghostscript.com/doc/current/Make.htm
    export CCAUX=$CC_FOR_BUILD
    ${lib.optionalString cupsSupport ''export CUPSCONFIG="${cups.dev}/bin/cups-config"''}

    rm -rf jpeg libpng zlib jasper expat tiff lcms2mt jbig2dec freetype cups/libs ijs openjpeg

    sed "s@if ( test -f \$(INCLUDE)[^ ]* )@if ( true )@; s@INCLUDE=/usr/include@INCLUDE=/no-such-path@" -i base/unix-aux.mak
  ''
  + lib.optionalString (stdenv.hostPlatform != stdenv.buildPlatform) ''
    # genarch/echogs (this file's "aux" code generators, compiled with
    # $CCAUX=$CC_FOR_BUILD above, not the main $CC) fail under gcc 15 +
    # glibc 2.42: glibc's own bits/stdint-uintn.h typedef trips
    # -Werror=declaration-after-statement, and env.NIX_CFLAGS_COMPILE below
    # (added for the same class of gcc-15 fallout) does not reach this
    # compiler instance -- $CC_FOR_BUILD is referenced via a bare env var
    # here, not a declared nativeBuildInputs/depsBuildBuild dependency, so
    # its wrapper's role markers are never set and it plausibly receives no
    # Nix-injected flags at all.
    #
    # The flag actually lives in configure.ac's `cflags_to_try` (~line 345),
    # which ./configure substitutes into GCFLAGS and from there into every
    # generated Makefile -- NOT in any base/*.mak file (an earlier version of
    # this patch stripped base/unix-gcc.mak, a dead legacy build path unused
    # when going through ./configure, and did nothing). Must run before the
    # `autoconf` call below, which regenerates ./configure from this file.
    # ghostscript's own configure.ac already strips this same flag for C++
    # (GXXFLAGS, ~line 3973) via the same sed pattern -- this extends that to C.
    sed -i 's/-Werror=declaration-after-statement//' configure.ac
  ''
  + ''
    sed "s@^ZLIBDIR=.*@ZLIBDIR=${zlib.dev}/include@" -i configure.ac

    # Sidestep a bug in autoconf-2.69 that sets the compiler for all checks to
    # $CXX after the part for the vendored copy of tesseract.
    # `--without-tesseract` is already passed to the outer ./configure, here we
    # make sure it is also passed to its recursive invocation for buildPlatform
    # checks when cross-compiling.
    substituteInPlace configure.ac \
      --replace-fail "--without-x" "--without-x --without-tesseract"

    autoconf
  ''
  + lib.optionalString stdenv.hostPlatform.isDarwin ''
    export DARWIN_LDFLAGS_SO_PREFIX=$out/lib/
  '';

  # GCC 15 defaults -Wdeclaration-after-statement to an error for C sources
  # using this pattern; downgrade back to a warning.
  ${if stdenv.hostPlatform != stdenv.buildPlatform then "env" else null}.NIX_CFLAGS_COMPILE =
    "-Wno-error=declaration-after-statement";

  configureFlags = [
    "CFLAGS=-std=gnu17"
    "--with-system-libtiff"
    "--without-tesseract"
  ]
  ++ lib.optionals dynamicDrivers [
    "--enable-dynamic"
    "--disable-hidden-visibility"
  ]
  ++ lib.optionals x11Support [
    "--with-x"
  ]
  ++ lib.optionals cupsSupport [
    "--enable-cups"
  ];

  # make check does nothing useful
  doCheck = false;

  # don't build/install statically linked bin/gs
  buildFlags = [
    "so"
  ]
  # without -headerpad, the following error occurs on Darwin when compiling with X11 support (as of 10.02.0)
  # error: install_name_tool: changing install names or rpaths can't be redone for: [...]libgs.dylib.10 (the program must be relinked, and you may need to use -headerpad or -headerpad_max_install_names)
  ++ lib.optional (x11Support && stdenv.hostPlatform.isDarwin) "LDFLAGS=-headerpad_max_install_names";
  installTargets = [ "soinstall" ];

  postInstall = ''
    ln -s gsc "$out"/bin/gs

    cp -r Resource "$out/share/ghostscript/${finalAttrs.version}"

    mkdir -p $fonts/share/fonts
    cp -rv ${fonts}/* "$fonts/share/fonts/"
    ln -s "$fonts/share/fonts" "$out/share/ghostscript/fonts"
  '';

  # validate dynamic linkage
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck

    $out/bin/gs --version
    $out/bin/gsx --version
    pushd examples
    for f in *.{ps,eps,pdf}; do
      echo "Rendering $f"
      $out/bin/gs \
        -dNOPAUSE \
        -dBATCH \
        -sDEVICE=bitcmyk \
        -sOutputFile=/dev/null \
        -r600 \
        -dBufferSpace=100000 \
        $f
    done
    popd # examples

    runHook postInstallCheck
  '';

  passthru.tests = {
    test-corpus-render = callPackage ./test-corpus-render.nix { };
    inherit
      graphicsmagick
      imagemagick
      libspectre
      lilypond
      pstoedit
      ;
    inherit (python3.pkgs) matplotlib;
  };

  meta = {
    homepage = "https://www.ghostscript.com/";
    changelog = "https://ghostscript.readthedocs.io/en/gs${finalAttrs.version}/News.html";
    description = "PostScript interpreter (mainline version)";
    longDescription = ''
      Ghostscript is the name of a set of tools that provides (i) an
      interpreter for the PostScript language and the PDF file format,
      (ii) a set of C procedures (the Ghostscript library) that
      implement the graphics capabilities that appear as primitive
      operations in the PostScript language, and (iii) a wide variety
      of output drivers for various file formats and printers.
    '';
    license = lib.licenses.agpl3Plus;
    platforms = lib.platforms.all;
    maintainers = with lib.maintainers; [ tobim ];
    mainProgram = "gs";
  };
})

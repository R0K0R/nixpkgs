{
  stdenv,
  lib,
  src,
  version,
  bison,
  flex,
  gperf,
  lndir,
  perl,
  pkg-config,
  copyPathToStore,
  makeSetupHook,
  which,
  cmake,
  ninja,
  libproxy,
  libxcb-cursor,
  libxtst,
  libxdmcp,
  zstd,
  double-conversion,
  util-linux,
  systemdLibs,
  systemdSupport ? stdenv.hostPlatform.isLinux,
  libb2,
  md4c,
  mtdev,
  lksctp-tools,
  libselinux,
  libsepol,
  vulkan-headers,
  vulkan-loader,
  libthai,
  libdrm,
  libgbm,
  libdatrie,
  lttng-ust,
  libepoxy,
  dbus,
  fontconfig,
  freetype,
  glib,
  harfbuzz,
  icu,
  libx11,
  libxcomposite,
  libxext,
  libxi,
  libxrender,
  libjpeg,
  libpng,
  libxcb,
  libxkbcommon,
  libxml2,
  libxslt,
  openssl,
  pcre2,
  sqlite,
  udev,
  libxcb-util,
  libxcb-image,
  libxcb-keysyms,
  libxcb-render-util,
  libxcb-wm,
  zlib,
  at-spi2-core,
  unixodbc,
  unixodbcDrivers,
  libGL,
  # darwin
  moltenvk,
  moveBuildTree,
  darwinVersionInputs,
  xcbuild,
  # mingw
  pkgsBuildBuild,
  # optional dependencies
  cups,
  libmysqlclient,
  libpq,
  withGtk3 ? false,
  gtk3,
  withLibinput ? false,
  libinput,
  withWayland ? lib.meta.availableOn stdenv.hostPlatform wayland,
  wayland,
  wayland-scanner,
  # options
  qttranslations ? null,
  fetchpatch,
}:

let
  isCrossBuild = !stdenv.buildPlatform.canExecute stdenv.hostPlatform;
  fix_qt_builtin_paths = copyPathToStore ../../hooks/fix-qt-builtin-paths.sh;
  fix_qt_module_paths = copyPathToStore ../../hooks/fix-qt-module-paths.sh;
  qtPluginPrefix = "lib/qt-6/plugins";
  qtQmlPrefix = "lib/qt-6/qml";
in
stdenv.mkDerivation {
  pname = "qtbase";

  inherit src version;

  propagatedBuildInputs = [
    libxml2
    libxslt
    openssl
    sqlite
    zlib
    libGL
    vulkan-headers
    vulkan-loader
    # Text rendering
    harfbuzz
    icu
    # Image formats
    libjpeg
    libpng
    pcre2
    zstd
    libb2
    md4c
    double-conversion
  ]
  ++ lib.optionals (!stdenv.hostPlatform.isMinGW) [
    libproxy
    dbus
    glib
    # unixodbc drivers
    unixodbc
    unixodbcDrivers.psql
    unixodbcDrivers.sqlite
    unixodbcDrivers.mariadb
  ]
  ++ lib.optionals systemdSupport [
    systemdLibs
  ]
  ++ lib.optionals stdenv.hostPlatform.isLinux [
    util-linux
    mtdev
    lksctp-tools
    libselinux
    libsepol
    lttng-ust
    libthai
    libdrm
    libgbm
    libdatrie
    udev
    # Text rendering
    fontconfig
    freetype
    # X11 libs
    libx11
    libxcomposite
    libxext
    libxi
    libxrender
    libxcb
    libxkbcommon
    libxcb-util
    libxcb-image
    libxcb-keysyms
    libxcb-render-util
    libxcb-wm
    libxdmcp
    libxtst
    libxcb-cursor
    libepoxy
  ]
  ++ lib.optional (cups != null && lib.meta.availableOn stdenv.hostPlatform cups) cups
  ++ lib.optionals withWayland [
    wayland
    wayland-scanner
  ];

  buildInputs =
    lib.optionals (lib.meta.availableOn stdenv.hostPlatform at-spi2-core) [
      at-spi2-core
    ]
    ++ lib.optionals stdenv.hostPlatform.isDarwin (darwinVersionInputs ++ [ moltenvk ])
    ++ lib.optional withGtk3 gtk3
    ++ lib.optional withLibinput libinput
    ++ lib.optional (libmysqlclient != null && !stdenv.hostPlatform.isMinGW) libmysqlclient
    ++ lib.optional (libpq != null && lib.meta.availableOn stdenv.hostPlatform libpq) libpq;

  nativeBuildInputs = [
    bison
    flex
    gperf
    lndir
    perl
    pkg-config
    which
    cmake
    ninja
  ]
  ++ lib.optionals stdenv.hostPlatform.isDarwin [ moveBuildTree ];

  propagatedNativeBuildInputs = [
    lndir
  ]
  # I’m not sure if this is necessary, but the macOS mkspecs stuff
  # tries to call `xcrun xcodebuild`, so better safe than sorry.
  ++ lib.optionals stdenv.hostPlatform.isDarwin [ xcbuild ]
  # wayland-scanner needs to be propagated as both build
  # (for the wayland-scanner binary) and host (for the
  # actual wayland.xml protocol definition)
  ++ lib.optionals withWayland [
    wayland
    wayland-scanner
  ];

  strictDeps = true;

  enableParallelBuilding = true;

  patches = [
    # look for Qt plugins in directories on PATH
    ./derive-plugin-load-path-from-PATH.patch

    # allow translations to be found outside of install prefix, as is the case in our split builds
    ./allow-translations-outside-prefix.patch

    # make internal find_package calls between Qt components work with split builds
    ./use-cmake-path.patch

    # always link to libraries by name in qmake-generated build scripts
    ./qmake-always-use-libname.patch
    # always explicitly list includedir in qmake-generated pkg-config files
    ./qmake-fix-includedir.patch

    # don't generate SBOM files by default, they don't work with our split installs anyway
    ./no-sbom.patch

    # use cmake from PATH in qt-cmake wrapper, to avoid qtbase runtime-depending on cmake
    ./use-cmake-from-path.patch

    # macdeployqt fixes
    # FIXME: these should probably be a wrapper
    ./macdeployqt-fixes.patch
  ];

  postPatch = lib.optionalString stdenv.hostPlatform.isDarwin ''
    # TODO: Verify that this catches all the occurrences?
    for file in \
      cmake/QtPublicAppleHelpers.cmake \
      mkspecs/features/mac/asset_catalogs.prf \
      mkspecs/features/mac/default_pre.prf \
      mkspecs/features/mac/sdk.mk \
      mkspecs/features/mac/sdk.prf \
      mkspecs/features/permissions.prf \
      src/corelib/Qt6CoreMacros.cmake
    do
      substituteInPlace "$file" \
        --replace-quiet /usr/bin/xcrun '${lib.getExe' xcbuild "xcrun"}' \
        --replace-quiet /usr/bin/xcode-select '${lib.getExe' xcbuild "xcode-select"}' \
        --replace-quiet /usr/libexec/PlistBuddy '${lib.getExe' xcbuild "PlistBuddy"}'
    done

    # Unlike Apple's PlistBuddy, xcbuild's only accepts capitalized commands,
    # so the usage-description probe in permissions.prf always fails and the
    # darwin permission plugins (Bluetooth, camera, ...) are silently never
    # linked into qmake-built apps.
    substituteInPlace mkspecs/features/permissions.prf \
      --replace-fail "-c 'print " "-c 'Print "

    substituteInPlace mkspecs/common/macx.conf \
      --replace-fail 'CONFIG += ' 'CONFIG += no_default_rpath '
  '';

  preHook = ''
    . ${fix_qt_builtin_paths}
    . ${fix_qt_module_paths}
  '';

  cmakeFlags = [
    # makes Qt print the configure summary
    "--log-level=STATUS"

    "-DQT_EMBED_TOOLCHAIN_COMPILER=OFF"
    "-DINSTALL_PLUGINSDIR=${qtPluginPrefix}"
    "-DINSTALL_QMLDIR=${qtQmlPrefix}"
    "-DQT_FEATURE_libproxy=ON"
    "-DQT_FEATURE_system_sqlite=ON"
    "-DQT_FEATURE_openssl_linked=ON"
    "-DQT_FEATURE_vulkan=ON"
    # don't leak OS version into the final output
    # https://bugreports.qt.io/browse/QTBUG-136060
    "-DCMAKE_SYSTEM_VERSION="
  ]
  ++ lib.optionals (!stdenv.hostPlatform.isDarwin) [
    "-DQT_FEATURE_sctp=ON"
    "-DQT_FEATURE_journald=${if systemdSupport then "ON" else "OFF"}"
  ]
  ++ lib.optionals stdenv.hostPlatform.isDarwin [
    "-DQT_FEATURE_rpath=OFF"
    "-DQT_NO_XCODE_MIN_VERSION_CHECK=ON"
    # This is only used for the min version check, which we disabled above.
    # When this variable is not set, cmake tries to execute xcodebuild
    # to query the version.
    "-DQT_INTERNAL_XCODE_VERSION=0.1"
  ]
  ++ lib.optionals isCrossBuild [
    "-DQT_HOST_PATH=${pkgsBuildBuild.qt6.qtbase}"
    "-DQt6HostInfo_DIR=${pkgsBuildBuild.qt6.qtbase}/lib/cmake/Qt6HostInfo"
  ]
  ++ lib.optional (
    qttranslations != null && !isCrossBuild
  ) "-DINSTALL_TRANSLATIONSDIR=${qttranslations}/translations";

  env = {
    NIX_CFLAGS_COMPILE = "-DNIXPKGS_QT_PLUGIN_PREFIX=\"${qtPluginPrefix}\"";
  }
  # cmake re-emits the cross-compiler's implicit glibc include path as an
  # explicit -isystem, which GCC promotes ahead of its own built-in C++
  # system directories (an explicit -isystem takes priority, and GCC
  # deduplicates the now-redundant built-in glibc entry away). <cstdlib>'s
  # #include_next <stdlib.h> then can't find stdlib.h, because glibc ends up
  # after the C++ headers in the search order instead of before them.
  #
  # Fix: inject the cross compiler's C++ headers via
  # NIX_CXXFLAGS_COMPILE_BEFORE (C++-only) so they land ahead of cmake's
  # -isystem glibc entry. Using NIX_CFLAGS_COMPILE_BEFORE instead would bleed
  # into plain C compilation too, where GCC 15's c++/stdatomic.h (which only
  # defines C++23 using-declarations) would shadow the real C11
  # <stdatomic.h>, breaking anything that needs the latter.
  # -isystem, not -I: -I for a built-in system directory is silently
  # deduplicated away by GCC, but -isystem is respected in the given order.
  # Both the generic and target-specific include dirs are needed (the latter
  # provides bits/c++config.h).
  // lib.optionalAttrs (isCrossBuild || (stdenv.isIntraISACross or false)) {
    NIX_CXXFLAGS_COMPILE_BEFORE =
      "-isystem ${stdenv.cc.cc}/include/c++/${lib.getVersion stdenv.cc.cc}"
      + " -isystem ${stdenv.cc.cc}/include/c++/${lib.getVersion stdenv.cc.cc}/${stdenv.hostPlatform.config}";
  };

  # qatomicwait.cpp compiles with -mwaitpkg (the UMWAIT instruction) as part of
  # libQt6Core, which makes waitpkg a *required* CPU feature for every tool
  # that links it (rcc, qmlimportscanner, moc, ...) -- including the
  # native/BUILD-platform copies of those tools, which must run on whatever
  # machine is actually doing the build, not just on hosts new enough to
  # support waitpkg. Strip the flag from the generated ninja rules after
  # configure so native tools work on any x86_64 host.
  ${if !isCrossBuild && (stdenv.isIntraISACross or false) then "postConfigure" else null} = ''
    find . -name '*.ninja' | xargs sed -i 's/ -mwaitpkg//g'
  '';

  outputs = [
    "out"
    "dev"
  ];
  separateDebugInfo = true;

  moveToDev = false;

  postFixup = ''
    moveToOutput      "mkspecs/modules" "$dev"
    fixQtModulePaths  "$dev/mkspecs/modules"
    # fixQtBuiltinPaths reads qtPluginPrefix/qtQmlPrefix from the environment,
    # but the setup hook only exports them for downstream packages; without
    # them e.g. $$[QT_INSTALL_PLUGINS] in qt.prf is rewritten to "$out/"
    # instead of "$out/${qtPluginPrefix}", breaking static plugin linking.
    qtPluginPrefix=${qtPluginPrefix} qtQmlPrefix=${qtQmlPrefix} \
      fixQtBuiltinPaths "$out" '*.pr?'

    # @out@ would be automagically replaced inside makeSetupHook by the output of that derivation,
    # but we need it to be the output of this derivation.
    # Use a different placeholder and explicitly substitute this
    # to keep compatibility with __structuredAttrs and avoid substituteAll.
    substituteInPlace "''${!outputDev}/nix-support/setup-hook" \
      --replace-fail "@qtbaseOut@" $out
  ''
  + lib.optionalString stdenv.hostPlatform.isLinux ''
    # FIXME: not sure why this isn't added automatically?
    patchelf --add-rpath "${libmysqlclient}/lib/mariadb" $out/${qtPluginPrefix}/sqldrivers/libqsqlmysql.so
    patchelf --add-rpath "${vulkan-loader}/lib" --add-needed "libvulkan.so" $out/lib/libQt6Gui.so
  '';

  dontWrapQtApps = true;

  setupHook =
    let
      hook = makeSetupHook {
        name = "qtbase6-setup-hook";
        substitutions = {
          inherit
            fix_qt_builtin_paths
            fix_qt_module_paths
            qtPluginPrefix
            qtQmlPrefix
            ;
        };
        meta.license = lib.licenses.mit;
      } (
        /*
          In intra-ISA cross builds the build platform's qtbase (for cmake's
          tools: rcc, moc, qmlcachegen) and the host's (the library being
          linked) are both set up, the host's second. They share the ABI, so
          the mismatch is a false positive. Patched here and not in the file,
          which native builds take from the binary cache.
        */
        if stdenv.isIntraISACross or false then
          let
            official = builtins.readFile ../../hooks/qtbase-setup-hook.sh;
            patched =
              lib.replaceStrings
                [
                  ''"$__nix_qtbase" != "@qtbaseOut@"''
                  ''"''${qttoolsPathSeen:-}" != "$1"''
                ]
                [
                  ''"$__nix_qtbase" != "@qtbaseOut@" && "''${NIX_IS_INTRA_ISA_CROSS-}" != "1"''
                  ''"''${qttoolsPathSeen:-}" != "$1" && "''${NIX_IS_INTRA_ISA_CROSS-}" != "1"''
                ]
                official;
          in
          assert patched != official;
          builtins.toFile "qtbase-setup-hook.sh" patched
        else
          ../../hooks/qtbase-setup-hook.sh
      );
    in
    "${hook}/nix-support/setup-hook";

  passthru = {
    inherit qtPluginPrefix qtQmlPrefix;
  };

  __structuredAttrs = true;

  meta = {
    homepage = "https://www.qt.io/";
    description = "Cross-platform application framework for C++";
    license = with lib.licenses; [
      fdl13Plus
      gpl2Plus
      lgpl21Plus
      lgpl3Plus
    ];
    maintainers = with lib.maintainers; [
      nickcao
      LunNova
    ];
    platforms = lib.platforms.unix ++ lib.platforms.windows;
  };
}

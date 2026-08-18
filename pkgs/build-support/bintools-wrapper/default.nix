# The Nixpkgs CC is not directly usable, since it doesn't know where
# the C library and standard header files are. Therefore the compiler
# produced by that package cannot be installed directly in a user
# environment and used from the command line. So we use a wrapper
# script that sets up the right environment variables so that the
# compiler and the linker just "work".

{
  name ? "",
  lib,
  stdenvNoCC,
  runtimeShell,
  bintools ? null,
  libc ? null,
  coreutils ? null,
  gnugrep ? null,
  apple-sdk ? null,
  netbsd ? null,
  sharedLibraryLoader ?
    if libc == null then
      null
    else if stdenvNoCC.targetPlatform.isNetBSD then
      if !(targetPackages ? netbsd) then
        netbsd.ld_elf_so
      else if libc != targetPackages.netbsd.headers then
        targetPackages.netbsd.ld_elf_so
      else
        null
    else
      lib.getLib libc,
  nativeTools,
  noLibc ? false,
  nativeLibc,
  nativePrefix ? "",
  propagateDoc ? bintools != null && bintools ? man,
  extraPackages ? [ ],
  extraBuildCommands ? "",
  isGNU ? bintools.isGNU or false,
  isLLVM ? bintools.isLLVM or false,
  isCCTools ? bintools.isCCTools or false,
  expand-response-params,
  targetPackages ? { },
  wrapGas ? false,

  # Note: the hardening flags are part of the bintools-wrapper, rather than
  # the cc-wrapper, because a few of them are handled by the linker.
  defaultHardeningFlags ? [
    "bindnow"
    "format"
    "fortify"
    "fortify3"
    "libcxxhardeningfast"
    "pic"
    "relro"
    "stackclashprotection"
    "stackprotector"
    "strictflexarrays1"
    "strictoverflow"
    "zerocallusedregs"
  ],
}:

assert propagateDoc -> bintools ? man;
assert nativeTools -> !propagateDoc && nativePrefix != "";
assert !nativeTools -> bintools != null && coreutils != null && gnugrep != null;
assert !(nativeLibc && noLibc);
assert (noLibc || nativeLibc) == (libc == null);

let
  inherit (lib)
    attrByPath
    concatStringsSep
    getBin
    getDev
    getLib
    getName
    getVersion
    hasSuffix
    optional
    optionalAttrs
    optionals
    optionalString
    removePrefix
    replaceStrings
    ;

  inherit (stdenvNoCC) hostPlatform targetPlatform;

  # Prefix for binaries. Customarily ends with a dash separator.
  #
  # TODO(@Ericson2314) Make unconditional, or optional but always true by
  # default.
  targetPrefix = optionalString (targetPlatform != hostPlatform) (targetPlatform.config + "-");
  exeSuffix = stdenvNoCC.hostPlatform.extensions.executable;

  bintoolsVersion = getVersion bintools;
  bintoolsName = removePrefix targetPrefix (getName bintools);

  libc_bin = optionalString (libc != null) (getBin libc);
  libc_dev = optionalString (libc != null) (getDev libc);
  libc_lib = optionalString (libc != null) (getLib libc);
  bintools_bin = optionalString (!nativeTools) (getBin bintools);
  # The wrapper scripts use 'cat' and 'grep', so we may need coreutils.
  coreutils_bin = optionalString (!nativeTools) (getBin coreutils);

  # See description in cc-wrapper. The gcc.arch term disambiguates two wrappers
  # that share a triple but differ in microarchitecture (intra-ISA cross);
  # without it accumulateRoles() hands each wrapper the other's role and their
  # NIX_LDFLAGS are merged.
  suffixSalt =
    replaceStrings [ "-" "." ] [ "_" "_" ] targetPlatform.config
    + lib.optionalString (targetPlatform.isDarwin && targetPlatform.isStatic) "_static"
    + lib.optionalString ((targetPlatform.gcc.arch or "") != "") (
      "_" + replaceStrings [ "-" "." ] [ "_" "_" ] targetPlatform.gcc.arch
    );

  # The dynamic linker has different names on different platforms. This is a
  # shell glob that ought to match it.
  dynamicLinker =
    if sharedLibraryLoader == null then
      ""
    else if targetPlatform.libc == "musl" then
      "${sharedLibraryLoader}/lib/ld-musl-*"
    else if targetPlatform.libc == "uclibc" then
      "${sharedLibraryLoader}/lib/ld*-uClibc.so.1"
    else if (targetPlatform.libc == "bionic" && targetPlatform.is32bit) then
      "/system/bin/linker"
    else if (targetPlatform.libc == "bionic" && targetPlatform.is64bit) then
      "/system/bin/linker64"
    else if targetPlatform.libc == "nblibc" then
      "${sharedLibraryLoader}/libexec/ld.elf_so"
    else if targetPlatform.system == "i686-linux" then
      "${sharedLibraryLoader}/lib/ld-linux.so.2"
    else if targetPlatform.system == "x86_64-linux" then
      "${sharedLibraryLoader}/lib/ld-linux-x86-64.so.2"
    else if targetPlatform.system == "s390x-linux" then
      "${sharedLibraryLoader}/lib/ld64.so.1"
    # ELFv1 (.1) or ELFv2 (.2) ABI
    else if targetPlatform.isPower64 then
      "${sharedLibraryLoader}/lib/ld64.so.*"
    # ARM with a wildcard, which can be "" or "-armhf".
    else if (with targetPlatform; isAarch32 && isLinux) then
      "${sharedLibraryLoader}/lib/ld-linux*.so.3"
    else if targetPlatform.system == "aarch64-linux" then
      "${sharedLibraryLoader}/lib/ld-linux-aarch64.so.1"
    else if targetPlatform.system == "powerpc-linux" then
      "${sharedLibraryLoader}/lib/ld.so.1"
    else if targetPlatform.system == "s390-linux" then
      "${sharedLibraryLoader}/lib/ld.so.1"
    else if targetPlatform.system == "s390x-linux" then
      "${sharedLibraryLoader}/lib/ld64.so.1"
    else if targetPlatform.isMips then
      "${sharedLibraryLoader}/lib/ld.so.1"
    # `ld-linux-riscv{32,64}-<abi>.so.1`
    else if targetPlatform.isRiscV then
      "${sharedLibraryLoader}/lib/ld-linux-riscv*.so.1"
    else if targetPlatform.isLoongArch64 then
      "${sharedLibraryLoader}/lib/ld-linux-loongarch*.so.1"
    else if targetPlatform.isDarwin then
      "/usr/lib/dyld"
    else if targetPlatform.isFreeBSD then
      "${sharedLibraryLoader}/libexec/ld-elf.so.1"
    else if targetPlatform.isOpenBSD then
      "${sharedLibraryLoader}/libexec/ld.so"
    else if hasSuffix "pc-gnu" targetPlatform.config then
      "ld.so.1"
    else
      "";

in

stdenvNoCC.mkDerivation {
  pname = targetPrefix + (if name != "" then name else "${bintoolsName}-wrapper");
  version = optionalString (bintools != null) bintoolsVersion;

  preferLocalBuild = true;

  outputs = [ "out" ] ++ optionals propagateDoc ([ "man" ] ++ optional (bintools ? info) "info");

  passthru = {
    inherit targetPrefix suffixSalt;
    inherit
      bintools
      libc
      nativeTools
      nativeLibc
      nativePrefix
      isGNU
      isLLVM
      ;

    emacsBufferSetup = pkgs: ''
      ; We should handle propagation here too
      (mapc
        (lambda (arg)
          (when (file-directory-p (concat arg "/lib"))
            (setenv "NIX_LDFLAGS_${suffixSalt}" (concat (getenv "NIX_LDFLAGS_${suffixSalt}") " -L" arg "/lib")))
          (when (file-directory-p (concat arg "/lib64"))
            (setenv "NIX_LDFLAGS_${suffixSalt}" (concat (getenv "NIX_LDFLAGS_${suffixSalt}") " -L" arg "/lib64"))))
        '(${concatStringsSep " " (map (pkg: "\"${pkg}\"") pkgs)}))
    '';

    inherit defaultHardeningFlags;
  };

  dontBuild = true;
  dontConfigure = true;

  enableParallelBuilding = true;

  unpackPhase = ''
    src=$PWD
  '';

  installPhase = ''
    mkdir -p $out/bin $out/nix-support

    wrap() {
      local dst="$1"
      local wrapper="$2"
      export prog="$3"
      export use_response_file_by_default=${if isCCTools then "1" else "0"}
      substituteAll "$wrapper" "$out/bin/$dst"
      chmod +x "$out/bin/$dst"
    }
  ''

  + (
    if nativeTools then
      ''
        echo ${nativePrefix} > $out/nix-support/orig-bintools

        ldPath="${nativePrefix}/bin"
      ''
    else
      ''
        echo $bintools_bin > $out/nix-support/orig-bintools

        ldPath="${bintools_bin}/bin"
      ''

      # Solaris needs an additional ld wrapper.
      + optionalString (targetPlatform.isSunOS && nativePrefix != "") ''
        ldPath="${nativePrefix}/bin"
        exec="$ldPath/${targetPrefix}ld"
        wrap ld-solaris ${./ld-solaris-wrapper.sh}
      ''
  )

  # If we are asked to wrap `gas` and this bintools has it,
  # then symlink it (`as` will be symlinked next).
  # This is mainly for the wrapped gnat-bootstrap on x86-64 Darwin,
  # as it must have both the GNU assembler from cctools (installed as `gas`)
  # and the Clang integrated assembler (installed as `as`).
  # See pkgs/os-specific/darwin/binutils/default.nix for details.
  + optionalString wrapGas ''
    if [ -e $ldPath/${targetPrefix}gas ]; then
      ln -s $ldPath/${targetPrefix}gas $out/bin/${targetPrefix}gas
    fi
  ''

  # Create symlinks for rest of the binaries.
  + ''
    for binary in objdump objcopy size strings as ar nm gprof dwp c++filt addr2line \
        ranlib readelf elfedit lld lld-link wasm-ld dlltool dllwrap windmc windres; do
      if [ -e $ldPath/${targetPrefix}''${binary}${exeSuffix} ]; then
        ln -s $ldPath/${targetPrefix}''${binary}${exeSuffix} $out/bin/${targetPrefix}''${binary}${exeSuffix}
      fi
    done

    if [ -e ''${ld:-$ldPath/${targetPrefix}ld}${exeSuffix} ]; then
      wrap ${targetPrefix}ld ${./ld-wrapper.sh} ''${ld:-$ldPath/${targetPrefix}ld}${exeSuffix}
    fi

    for variant in $ldPath/${targetPrefix}ld.*${exeSuffix}; do
      basename=$(basename "${if exeSuffix != "" then "\${variant%${exeSuffix}}" else "$variant"}")
      wrap $basename ${./ld-wrapper.sh} $variant
    done
  ''
  # NOTE: Nix-level `+ optionalString`, NOT `${optionalString ...}` inside the
  # string above. Interpolating it there leaves the preceding blank line and the
  # interpolation's own indentation in the script even when the condition is
  # false, so the builder text -- and therefore this wrapper's hash, and
  # therefore every package built with it -- differs from upstream on plain
  # native builds that can never take this branch. Concatenating at the Nix
  # level contributes exactly "" instead, keeping native wrappers byte-identical
  # to upstream and substitutable from cache.nixos.org.
  + optionalString (targetPrefix != "" && targetPlatform.config == stdenvNoCC.hostPlatform.config) ''
      # Intra-ISA cross: targetPlatform.config == hostPlatform.config but gcc.arch
      # differs (e.g. x86_64-unknown-linux-gnu + meteorlake vs znver5).
      # The cross bintools wrapper installs only prefixed names.  Build systems
      # (collect2, autoconf, qmake sub-makes) that use config-string comparison to
      # detect native/cross call plain binutils names assuming a native build.
      # Plain-name symlinks → HOST bintools are safe: same ABI, no code generation.
      #
      # Note: the targetPlatform.config guard is intentional and must NOT be
      # removed for true cross (e.g. x86_64 → aarch64).  In true cross, collect2
      # calls the prefixed ld (it detects cross via different config strings), and
      # plain `ld` in PATH must remain BUILD ld.  Generalizing to all cross would
      # shadow BUILD bintools with HOST bintools for any bare-name call.
      # strip is handled separately below: it isn't wrapped until the GNU
      # extra-strip-flags section further down, so at this point in the
      # script "$out/bin/${targetPrefix}strip" doesn't exist yet and this
      # loop's -e check would silently never fire for it.
      for binary in objdump objcopy nm ar ranlib as size strings readelf \
                    addr2line c++filt gprof dwp elfedit; do
        if [ -e "$out/bin/${targetPrefix}''${binary}${exeSuffix}" ]; then
          ln -sf "${targetPrefix}''${binary}${exeSuffix}" "$out/bin/''${binary}${exeSuffix}"
        fi
      done
      # `ld` plus every ld.* variant the wrap loop above produced (ld.bfd,
      # ld.gold, ld.lld).  gold and lld matter as much as bfd: GHC bakes
      # ("C compiler link flags","-fuse-ld=gold") into its settings file from
      # its own native build, and collect2 resolves -fuse-ld=<v> by searching
      # for a bare `ld.<v>` -- it never tries ${targetPrefix}ld.<v>.  With only
      # the prefixed name present it reports the generic
      # "collect2: fatal error: cannot find 'ld'", which surfaces as
      # "C compiler cannot create executables" from the autoconf link probe and
      # breaks every Haskell package carrying a configure script.
      #
      # Globbed rather than spelled out so this stays in step with that wrap
      # loop, which wraps whatever ld.* variants the bintools actually ship.
      for variant in "$out/bin/${targetPrefix}ld${exeSuffix}" \
                     "$out/bin/${targetPrefix}"ld.*"${exeSuffix}"; do
        [ -e "$variant" ] || continue
        bare=''${variant##*/}
        ln -sf "$bare" "$out/bin/''${bare#${targetPrefix}}"
      done
  '';

  strictDeps = true;
  depsTargetTargetPropagated = extraPackages;

  setupHooks = [
    ../setup-hooks/role.bash
    ./setup-hook.sh
  ];

  postFixup =
    ##
    ## General libc support
    ##
    optionalString (libc != null) (
      ''
        touch "$out/nix-support/libc-ldflags"
        echo "-L${libc_lib}${libc.libdir or "/lib"}" >> $out/nix-support/libc-ldflags

        echo "${libc_lib}" > $out/nix-support/orig-libc
        echo "${libc_dev}" > $out/nix-support/orig-libc-dev
      ''

      ##
      ## Dynamic linker support
      ##
      + optionalString (sharedLibraryLoader != null) ''
        if [[ -z ''${dynamicLinker+x} ]]; then
          echo "Don't know the name of the dynamic linker for platform '${targetPlatform.config}', so guessing instead." >&2
          local dynamicLinker="${sharedLibraryLoader}/lib/ld*.so.?"
        fi
      ''

      # Expand globs to fill array of options
      + ''
        dynamicLinker=($dynamicLinker)

        case ''${#dynamicLinker[@]} in
          0) echo "No dynamic linker found for platform '${targetPlatform.config}'." >&2;;
          1) echo "Using dynamic linker: '$dynamicLinker'" >&2;;
          *) echo "Multiple dynamic linkers found for platform '${targetPlatform.config}'." >&2;;
        esac

        if [ -n "''${dynamicLinker-}" ]; then
          echo $dynamicLinker > $out/nix-support/dynamic-linker

          ${
            if targetPlatform.isDarwin then
              ''
                printf "export LD_DYLD_PATH=%q\n" "$dynamicLinker" >> $out/nix-support/setup-hook
              ''
            else
              optionalString (sharedLibraryLoader != null) ''
                if [ -e ${sharedLibraryLoader}/lib/32/ld-linux.so.2 ]; then
                  echo ${sharedLibraryLoader}/lib/32/ld-linux.so.2 > $out/nix-support/dynamic-linker-m32
                fi
                touch $out/nix-support/ld-set-dynamic-linker
              ''
          }
        fi
      ''
      + optionalString (libc.w32api or null != null) ''
        echo '-L${lib.getLib libc.w32api}${libc.libdir or "/lib/w32api"}' >> $out/nix-support/libc-ldflags
      ''
    )

    ##
    ## User env support
    ##

    # Propagate the underling unwrapped bintools so that if you
    # install the wrapper, you get tools like objdump (same for any
    # binaries of libc).
    + optionalString (!nativeTools) ''
      printWords ${bintools_bin} ${
        optionalString (libc != null) libc_bin
      } > $out/nix-support/propagated-user-env-packages
    ''

    ##
    ## Man page and info support
    ##
    + optionalString propagateDoc (
      ''
        ln -s ${bintools.man} $man
      ''
      + optionalString (bintools ? info) ''
        ln -s ${bintools.info} $info
      ''
    )

    ##
    ## Hardening support
    ##

    # some linkers on some platforms don't support specific -z flags
    + ''
      export hardening_unsupported_flags=""
      if [[ "$($ldPath/${targetPrefix}ld -z now 2>&1 || true)" =~ un(recognized|known)\ option ]]; then
        hardening_unsupported_flags+=" bindnow"
      fi
      if [[ "$($ldPath/${targetPrefix}ld -z relro 2>&1 || true)" =~ un(recognized|known)\ option ]]; then
        hardening_unsupported_flags+=" relro"
      fi
    ''

    + optionalString hostPlatform.isCygwin ''
      hardening_unsupported_flags+=" pic"
    ''

    + optionalString (targetPlatform.isAvr || targetPlatform.isPE) ''
      hardening_unsupported_flags+=" relro bindnow"
    ''

    + optionalString (libc != null && targetPlatform.isAvr) ''
      for isa in avr5 avr3 avr4 avr6 avr25 avr31 avr35 avr51 avrxmega2 avrxmega4 avrxmega5 avrxmega6 avrxmega7 tiny-stack; do
        echo "-L${getLib libc}/avr/lib/$isa" >> $out/nix-support/libc-cflags
      done
    ''

    ##
    ## GNU specific extra strip flags
    ##

    # TODO(@sternenseemann): make a generic strip wrapper?
    +
      optionalString (bintools.isGNU or false || bintools.isLLVM or false || bintools.isCCTools or false)
        ''
          wrap ${targetPrefix}strip ${./gnu-binutils-strip-wrapper.sh} \
            "${bintools_bin}/bin/${targetPrefix}strip"
        ''

    # Intra-ISA cross bare-name symlink for strip -- see the comment above the
    # objdump/objcopy/nm/... loop earlier in this file. strip is wrapped only
    # here (above), after that loop already ran, so it needs its own
    # bare-name symlink once the wrapped binary actually exists.
    + optionalString (targetPrefix != "" && targetPlatform.config == stdenvNoCC.hostPlatform.config) ''
      if [ -e "$out/bin/${targetPrefix}strip${exeSuffix}" ]; then
        ln -sf "${targetPrefix}strip${exeSuffix}" "$out/bin/strip${exeSuffix}"
      fi
    ''

    ###
    ### Remove certain timestamps from final binaries
    ###
    + optionalString (targetPlatform.isDarwin && !(bintools.isGNU or false)) ''
      echo "export ZERO_AR_DATE=1" >> $out/nix-support/setup-hook
    ''

    + ''
      for flags in "$out/nix-support"/*flags*; do
        substituteInPlace "$flags" --replace $'\n' ' '
      done

      substituteAll ${./add-flags.sh} $out/nix-support/add-flags.sh
      substituteAll ${./add-hardening.sh} $out/nix-support/add-hardening.sh
      substituteAll ${../wrapper-common/utils.bash} $out/nix-support/utils.bash
      substituteAll ${../wrapper-common/darwin-sdk-setup.bash} $out/nix-support/darwin-sdk-setup.bash
    ''

    ###
    ### Ensure consistent LC_VERSION_MIN_MACOSX
    ###
    + optionalString targetPlatform.isDarwin ''
      substituteAll ${./add-darwin-ldflags-before.sh} $out/nix-support/add-local-ldflags-before.sh
    ''

    ##
    ## LLVM ranlab lacks -t option that libtool expects. We can just
    ## skip it
    ##

    + optionalString (isLLVM && targetPlatform.isOpenBSD) ''
      rm $out/bin/${targetPrefix}ranlib
      wrap \
        ${targetPrefix}ranlib ${./llvm-ranlib-wrapper.sh} \
        "${bintools_bin}/bin/${targetPrefix}ranlib"
    ''

    ##
    ## Extra custom steps
    ##
    + extraBuildCommands;

  env = {
    # for substitution in utils.bash
    # TODO(@sternenseemann): invent something cleaner than passing in "" in case of absence
    expandResponseParams = "${expand-response-params}/bin/expand-response-params";
    # TODO(@sternenseemann): rename env var via stdenv rebuild
    shell = (getBin runtimeShell + runtimeShell.shellPath or "");
    gnugrep_bin = optionalString (!nativeTools) gnugrep;
    rm = if nativeTools then "rm" else lib.getExe' coreutils "rm";
    mktemp = if nativeTools then "mktemp" else lib.getExe' coreutils "mktemp";
    wrapperName = "BINTOOLS_WRAPPER";
    inherit
      dynamicLinker
      targetPrefix
      suffixSalt
      coreutils_bin
      ;
    inherit
      bintools_bin
      libc_bin
      libc_dev
      libc_lib
      ;
    default_hardening_flags_str = toString defaultHardeningFlags;
    # These will become empty strings when not targeting Darwin.
    darwinPlatform = lib.optionalString targetPlatform.isDarwin targetPlatform.darwinPlatform;
    darwinSdkVersion = lib.optionalString targetPlatform.isDarwin targetPlatform.darwinSdkVersion;
    darwinMinVersion = lib.optionalString targetPlatform.isDarwin targetPlatform.darwinMinVersion;
    darwinMinVersionVariable = lib.optionalString targetPlatform.isDarwin targetPlatform.darwinMinVersionVariable;
    # Wrapped compilers should do something useful even when no SDK is provided at `DEVELOPER_DIR`.
    ${if stdenvNoCC.targetPlatform.isDarwin && apple-sdk != null then "fallback_sdk" else null} =
      apple-sdk.__spliced.buildTarget or apple-sdk;
  };

  __structuredAttrs = true;

  meta =
    let
      bintools_ = optionalAttrs (bintools != null) bintools;
    in
    (optionalAttrs (bintools_ ? meta) (removeAttrs bintools.meta [ "priority" ]))
    // {
      description =
        attrByPath [ "meta" "description" ] "System binary utilities" bintools_ + " (wrapper script)";
      priority = 10;
    };
}

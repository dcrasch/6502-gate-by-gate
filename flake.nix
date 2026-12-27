{
  description = "Our Own 6502, Gate by Gate — the OSS CAD Suite toolchain for the Sipeed Tang Nano FPGAs";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      # ------------------------------------------------------------------
      # The OSS CAD Suite release to use.
      #
      # The book was checked against the build of 2026-10-07 (see README.md:
      # the April 2026 build drew the chapter 6 picture wrong). We now track
      # the 2026-12-22 build; bump these to move on again, and keep the two
      # values in step.
      # ------------------------------------------------------------------
      ossCadSuiteVersion = "2026-12-22";
      ossCadSuiteStamp = "20261222";

      # ------------------------------------------------------------------
      # Prebuilt release assets and their hashes, by system.
      #
      # Only the system this flake was set up on is listed, because each
      # asset is a ~750 MB download and the hash has to be fetched to be
      # known. To add another system, get its asset from
      #   https://github.com/YosysHQ/oss-cad-suite-build/releases
      # and its hash with
      #   nix store prefetch-file --json <url>
      # then add an entry below (and the system to `systems`).
      # ------------------------------------------------------------------
      assets = {
        x86_64-linux = {
          name = "linux-x64";
          hash = "sha256-agI65oJTdVklxknaVY9gouwRyXX5XXDyQwtR8qrmzwc=";
        };
        # aarch64-linux = { name = "linux-arm64"; hash = "sha256-..."; };
        # x86_64-darwin = { name = "darwin-x64";  hash = "sha256-..."; };
        # aarch64-darwin = { name = "darwin-arm64"; hash = "sha256-..."; };
      };

      systems = builtins.attrNames assets;

      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f system);

      # The suite is self-contained: every launcher in `bin/` execs the
      # bundled `lib/ld-linux-x86-64.so.2` with `--library-path lib`, so it
      # runs on NixOS (or any Linux/macOS) without patching. We therefore
      # unpack it as-is and leave `fixupPhase` alone.
      mkOssCadSuite =
        pkgs:
        let
          asset = assets.${pkgs.stdenv.hostPlatform.system};
          gowinPython = pkgs.python3.withPackages (ps: [
            ps.numpy
            ps.msgspec
            ps.fastcrc
          ]);
        in
        pkgs.stdenv.mkDerivation {
          pname = "oss-cad-suite";
          version = ossCadSuiteVersion;

          src = pkgs.fetchurl {
            url =
              "https://github.com/YosysHQ/oss-cad-suite-build/releases/download/"
              + "${ossCadSuiteVersion}/oss-cad-suite-${asset.name}-${ossCadSuiteStamp}.tgz";
            hash = asset.hash;
          };

          # Nothing to configure or build, and we must not strip or patch
          # the binaries: they carry their own loader and libraries.
          dontConfigure = true;
          dontBuild = true;
          dontFixup = true;

          installPhase = ''
            runHook preInstall
            mkdir -p "$out"
            cp -a --no-preserve=ownership ./. "$out/"
            # Keep the bundled Apicula version, but use Nix Python so its
            # compiled dependencies run with the matching runtime.
            for tool in gowin_pack gowin_unpack gowin_pll; do
              rm "$out/bin/$tool"
              cat > "$out/bin/$tool" <<EOF
            #!${pkgs.runtimeShell}
            export PYTHONPATH="$out/lib/python3.11/site-packages"
            exec ${gowinPython}/bin/python3 -s "$out/libexec/$tool" "\$@"
            EOF
              chmod +x "$out/bin/$tool"
            done
            runHook postInstall
          '';

          meta = with nixpkgs.lib; {
            description = "Yosys, nextpnr, gowin_pack, openFPGALoader, Icarus Verilog and friends";
            homepage = "https://github.com/YosysHQ/oss-cad-suite-build";
            license = licenses.isc;
            platforms = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
            mainProgram = "yosys";
          };
        };

      # The extra environment the suite's own `environment` script sets,
      # minus the shell prompt fiddling.
      suiteEnv = ossCadSuite: ''
        export OSS_CAD_SUITE="${ossCadSuite}"
        export PATH="$OSS_CAD_SUITE/bin:$OSS_CAD_SUITE/py3bin:$PATH"
        export GHDL_PREFIX="$OSS_CAD_SUITE/lib/ghdl"
        export VERILATOR_ROOT="$OSS_CAD_SUITE/share/verilator"
        export OPENFPGALOADER_SOJ_DIR="$OSS_CAD_SUITE/share/openFPGALoader"
      '';
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        {
          oss-cad-suite = mkOssCadSuite pkgs;
          default = self.packages.${system}.oss-cad-suite;
        }
      );

      devShells = forAllSystems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
          ossCadSuite = self.packages.${system}.oss-cad-suite;
        in
        {
          default = pkgs.mkShell {
            packages = [
              ossCadSuite
              pkgs.cc65 # ca65, ld65, da65, from chapter 7 on
              pkgs.gnumake
              pkgs.python3 # chapter 4 on
              pkgs.curl # chapters 16 and 23 fetch their sources with it
              pkgs.git # for cloning cc65 and the like by hand
              pkgs.which
              pkgs.pkg-config # chapter 64's emulator is built with pkg-config
              pkgs.SDL2 # ... and SDL2, which chapters 64 and 65 run in
            ];

            shellHook = ''
              ${suiteEnv ossCadSuite}
              echo "OSS CAD Suite ${ossCadSuiteVersion} ready — try: yosys -V"
            '';
          };
        }
      );

      # Drop this into a NixOS configuration to let a normal user talk to
      # the Tang Nano over USB, and to put the toolchain on the system:
      #
      #   imports = [ ... inputs.6502-gate-by-gate.nixosModules.default ];
      #
      # The rule hands the board to the `dialout` group, so the user must
      # be in that group too, in the same configuration:
      #
      #   users.users.<name>.extraGroups = [ "dialout" ];
      nixosModules.default =
        { pkgs, ... }:
        {
          environment.systemPackages = [ self.packages.${pkgs.stdenv.hostPlatform.system}.oss-cad-suite ];

          # The Tang Nano 20K (and 9K) present their onboard debugger as an
          # FTDI FT2232 (0403:6010): a usb device, two tty ports, and a
          # hidraw node. openFPGALoader drives it through libusb. Give all
          # three to the `dialout` group, and put the user in it; without
          # that, only root can open the board.
          services.udev.extraRules = ''
            # tang nano 20k
            SUBSYSTEM=="usb|tty|hidraw", ATTRS{idVendor}=="0403", ATTRS{idProduct}=="6010", MODE="0660", GROUP="dialout"
          '';
        };
    };
}

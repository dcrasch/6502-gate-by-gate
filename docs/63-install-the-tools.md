# Chapter 63: Installing the Tools

Every chapter of this book builds a circuit with the same tools and sends it to the same board. Chapter 1 named them, and the README of the repository says where to get them. This chapter does that job once more, and makes it one command: the repository carries a `flake.nix`, and with Nix installed, `nix develop` opens a shell in which every tool is already there, at the version the book was checked against.

If you already have the tools from chapter 1, you can read this chapter and skip it; nothing in chapters 64 to 66 needs more than it.

## What the tools are

The circuits are written in Verilog and built by four tools, all of them free, and all of them part of the OSS CAD Suite:

| Tool | What it does |
|---|---|
| Yosys | reads the Verilog and turns it into the gates of the chip |
| nextpnr | places those gates on the chip and routes the wires between them |
| gowin_pack | turns the result into the file the board's chip understands |
| openFPGALoader | sends that file to the board over the USB-C cable |

Two more of the suite are used along the way: Icarus Verilog, which runs the test benches, and the small `gowin` tools that go with `gowin_pack`. From chapter 7 on, the programs for the processor are built by cc65: `ca65` and `ld65` at first, and from chapter 65 the compiler `cc65` and the front end `cl65`.

Around those, the Makefiles use `make`, Python 3 and, in chapters 16 and 23, `curl`, which fetches the code those two chapters do not carry. Chapter 64's emulator adds two more: `pkg-config` and SDL2.

## The flake

Nix keeps software in a store of its own, so that a program and everything it needs are described once and come out the same everywhere. A *flake* is one such description. The `flake.nix` at the root of the repository describes the whole toolchain of this book.

Install Nix once, from <https://nixos.org/download>, then open a terminal in the repository and type:

```
nix develop
```

The first time, it downloads the suite, which is large; after that the suite is already in the store. You are then in a shell in which every tool above is on the `PATH`, and it says so:

```
OSS CAD Suite 2026-12-22 ready — try: yosys -V
```

Check it if you like:

```
yosys -V
cc65 --version
make --version
```

Leave the shell with `exit`. Nothing is installed outside the Nix store, and nothing is left behind.

Inside that shell, every `make` command of every chapter works as the chapters describe, with one difference: the `source ~/oss-cad-suite/environment` line of chapter 1 is not needed, because the flake has already done what that line does.

## What the flake pins

The flake does not build the suite. It downloads the suite's prebuilt release — the same one the README tells you to take — and puts it in the store. Two values say which release, and they are kept in step:

```nix
ossCadSuiteVersion = "2026-12-22";
ossCadSuiteStamp   = "20261222";
```

and, for each kind of machine, a hash:

```nix
assets = {
  x86_64-linux = {
    name = "linux-x64";
    hash = "sha256-agI65oJTdVklxknaVY9gouwRyXX5XXDyQwtR8qrmzwc=";
  };
};
```

The version is the name of the release; the stamp is the date its files were built, which is not always the same day; and the hash is what makes the download the same bytes every time, whatever the network does.

Only the machine the flake was set up on is listed, because each asset is a large download and its hash has to be fetched once to be known. To add another kind of machine, take its asset from the releases page (below) and ask Nix for the hash:

```
nix store prefetch-file --json \
  https://github.com/YosysHQ/oss-cad-suite-build/releases/download/2026-12-22/oss-cad-suite-linux-arm64-20261222.tgz
```

then add an entry beside the one above, with the `name` and the `hash` it gives.

## Taking the latest release

The suite lives at <https://github.com/YosysHQ/oss-cad-suite-build>. Each release is one file of about 750 MB, holding every tool and the libraries they need. There is one for each kind of machine:

| Asset | For |
|---|---|
| `oss-cad-suite-linux-x64-….tgz` | 64-bit Linux |
| `oss-cad-suite-linux-arm64-….tgz` | 64-bit Linux on ARM |
| `oss-cad-suite-darwin-x64-….tgz` | Intel Mac |
| `oss-cad-suite-darwin-arm64-….tgz` | Apple-silicon Mac |

There are two ways to take one. The first is the page that always points at the newest:

<https://github.com/YosysHQ/oss-cad-suite-build/releases/latest>

Open it, take the asset for your machine, unpack it, and run its `environment` script once in each terminal, as chapter 1 said:

```
tar xzf oss-cad-suite-linux-x64-*.tgz
source oss-cad-suite/environment
yosys -V
```

The second way is the list of every release:

<https://github.com/YosysHQ/oss-cad-suite-build/releases>

Take a dated one, if you would rather have exactly the build the book was checked against. Chapter 6 keeps its picture in the block memory of the chip, and with the build of April 2026 that picture came out wrong on my monitor; the build of October 7, 2026 is right, and the flake above pins a later one still.

To move the flake to a newer release, change the two values and the hash to match, and the next `nix develop` fetches it.

## On NixOS, and the board

On Linux the board needs one thing more. The Tang Nano presents its onboard debugger as an FTDI FT2232, at USB `0403:6010`. It is not one device but several: a `usb` device, which `openFPGALoader` drives through libusb to send a circuit to the chip; two `tty` ports, which are the serial link the chapters talk over; and a `hidraw` node. All of them belong to root until a rule says otherwise, and until then only root can open the board.

The rule gives all three to the `dialout` group, and the mode `0660` lets the group read and write them:

```nix
# tang nano 20k
services.udev.extraRules = ''
  SUBSYSTEM=="usb|tty|hidraw", ATTRS{idVendor}=="0403", ATTRS{idProduct}=="6010", MODE="0660", GROUP="dialout"
'';
```

Because the rule hands the board to a group, you must be in that group as well:

```nix
users.users.<your-user>.extraGroups = [ "dialout" ];
```

On NixOS, the flake's module writes that rule and adds the toolchain, so the import is enough for the rule; the `extraGroups` line is yours, because a module cannot know which user is yours:

```nix
{
  inputs.6502-gate-by-gate.url = "github:dcrasch/6502-gate-by-gate";
  # ...
  imports = [ inputs.6502-gate-by-gate.nixosModules.default ];

  users.users.<your-user>.extraGroups = [ "dialout" ];
}
```

If you would rather not use the module, the two snippets above are all there is to it. Either way, rebuild and log out and in again, so that the new group is yours.

On a Linux that is not NixOS, the same two things are done by hand: the rule goes into a file in `/etc/udev/rules.d/` (`99-tangnano.rules`, say), the rules are reloaded, and you are added to the group.

```
sudo tee /etc/udev/rules.d/99-tangnano.rules >/dev/null <<'EOF'
# tang nano 20k
SUBSYSTEM=="usb|tty|hidraw", ATTRS{idVendor}=="0403", ATTRS{idProduct}=="6010", MODE="0660", GROUP="dialout"
EOF
sudo udevadm control --reload-rules && sudo udevadm trigger
sudo usermod -aG dialout "$USER"     # then log out and in again
```

On Windows, read `WINDOWS.md` first: the board needs another USB driver, and the Windows version of the suite has no `make`.

## Where we are

The tools are in place, pinned to one release of the OSS CAD Suite, and one command brings them back on any machine. With them, the three chapters that follow do their work: chapter 64 runs the computer of chapter 23 in software, chapter 65 writes a program for it in C, and chapter 66 gives it a card.

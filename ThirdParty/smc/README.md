# smc (Apple System Management Control tool)

- Upstream: <https://github.com/hholtmann/smcFanControl>, directory `smc-command/` (`smc.c`, `smc.h`).
- Authors: devnull (2006), Michael Wilber (2013).
- License: GNU GPL version 2 or (at your option) any later version. The notice is at the top of `smc.c`.
  GPLv2-or-later code may be redistributed under GPLv3, which is how it is combined with LeanMac.
- `smc.h` is the upstream header. The vendored `smc.c` has local changes to validate key and write input sizes,
  propagate SMC failures to the helper, and compile as a bounded command-line tool.

```bash
Scripts/build-smc.sh        # builds build/smc from source and prints its SHA-256
```

The release build compiles this source with the selected Xcode toolchain and macOS 14 deployment target.
The privileged installer copies the binary to a root-owned location. Validate supported charge-control behavior on
Apple Silicon before publishing a release that changes the helper or these sources.

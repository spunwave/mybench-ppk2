# mybench-ppk2

The Nordic Power Profiler Kit II for [libmybench](https://github.com/spunwave/libmybench), the open device
library of [MYBENCH](https://mybench.spunwave.com): plain C11, MPL-2.0 (see [LICENSE](LICENSE)).

- **lmb-ppk2**, the libmybench plugin: protocol core, simulator, device layer on the serial transport,
  `.ppk2` files (read and write); family of the device model (PowerSupply, CurrentStream, LogicInput, plus
  a simulated PPK2 `sim:ppk2` with the SimControl facet). Tested end to end against the simulator.
- **`mybench_ppk2::ppk2`**, the same as a library, for applications that link the family statically
  (WebAssembly, tests) or use the `.ppk2` format and the device layer directly.
- **`ppk2-tool`**, the command line.
- The serial transport (`transports/serial`): list ports with their USB ids and interface (Linux sysfs,
  macOS IOKit, Windows SetupAPI), open raw with DTR, timed reads, exclusive use (busy detection).

Up to libmybench 0.3.1 (ppk2 0.3.1) this code was `drivers/ppk2/` (and `transports/serial/`, `third_party/miniz/`) of
libmybench; its history came along. How it was written without vendor code: [CLEANROOM.md](CLEANROOM.md).

## Build

Against an installed libmybench (0.4, the first without the PPK2, with its tools for the plugin test):

```sh
cmake -S libmybench -B build-lmb -G Ninja && cmake --build build-lmb && cmake --install build-lmb --prefix "$PWD/prefix"
cmake -S . -B build -G Ninja -DCMAKE_PREFIX_PATH="$PWD/prefix" -DPPK2_WERROR=ON
cmake --build build
ctest --test-dir build --output-on-failure
```

Or inside a project that adds libmybench first: `add_subdirectory(libmybench)` then
`add_subdirectory(mybench-ppk2)`; the library is then also `libmybench::ppk2`, and the plugin target is
`mybench_ppk2_plugin` (file `lmb-ppk2`, in `<build>/plugins/`).

| Option | Default | |
|---|---|---|
| `PPK2_PLUGIN` | ON | the plugin lmb-ppk2 |
| `PPK2_SERIAL` | ON | the serial transport; without it there is no device layer (simulator and files only) |
| `PPK2_BUILD_TESTS` / `_TOOLS` | ON at the top level | unit tests, `ppk2-tool`; the plugin test runs libmybench's `lmb-tool` (`LMB_TOOL`) |
| `PPK2_FUZZ` | OFF | libFuzzer targets (clang): `ppk2_fuzz_meta`, `ppk2_fuzz_stream`, `ppk2_fuzz_file` |
| `BUILD_SHARED_LIBS` | OFF | a shared `mybench-ppk2` exports only the public API (`ppk2_*`, `lmb_serial_*`, `lmb_ppk2_*`) |

`.ppk2` files are ZIP archives; the reader and writer use miniz 3.1.2 (MIT), vendored in `third_party/miniz/`
and built in with hidden symbols.

## ppk2-tool

```sh
ppk2-tool sim --seconds 1 --amps 2e-5 > capture.bin   # simulated capture (metadata + samples)
ppk2-tool meta capture.bin                            # metadata, coefficients, fallbacks
ppk2-tool decode capture.bin > capture.csv            # index,time_s,current_a,range,adc,logic,flags
ppk2-tool decode --ppk2 capture.ppk2 capture.bin      # the same capture as a .ppk2 file
ppk2-tool info capture.ppk2                           # rate, start time, records, minimap
ppk2-tool export capture.ppk2 > capture.csv           # .ppk2 -> CSV

ppk2-tool list                                        # PPK2 serial ports (USB interface, serial number)
ppk2-tool capture --port /dev/ttyACM0 --mv 3300 --power --seconds 5 --ppk2 run.ppk2
ppk2-tool sim-port --amps 2.5e-5                      # simulated PPK2 on a pseudo-terminal (not Windows):
                                                      # prints its path, use it as --port
```

`capture` opens the port (exclusively), stops a stream left running by another program, reads the
unit's calibration, sets the supply mode and voltage, powers the device under test if asked, and
records at 100 kS/s; samples lost on the way are counted as gaps. Closing powers the DUT off.

`decode` reads any raw byte capture of the measurement port, so a first hardware session can use a
plain serial terminal to record bytes and decode them here.

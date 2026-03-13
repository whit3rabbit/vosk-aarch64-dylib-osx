# vosk-aarch64-dylib-osx

The [vosk-api](https://github.com/alphacep/vosk-api) project does not provide a pre-built `libvosk.dylib` for macOS on Apple Silicon. This repo builds it from source, patching the upstream kaldi/vosk build system to remove hardcoded x86 SSE flags (`-msse -msse2`) that prevent ARM64 compilation.

It also supports building `libvosk.so` for Raspberry Pi (Linux aarch64) via Docker.

Current vosk-api build version: **0.3.75**

## Pre-built library

Pre-built libraries are available in the repo:

- **macOS (Apple Silicon):** [`dist/vosk-0.3.75-osx-arm64/libvosk.dylib`](https://github.com/whit3rabbit/vosk-aarch64-dylib-osx/raw/main/dist/vosk-0.3.75-osx-arm64/libvosk.dylib) -- Mach-O arm64, Accelerate framework
- **Raspberry Pi (Linux aarch64):** [`dist/vosk-0.3.75-pi-aarch64/libvosk.so`](https://github.com/whit3rabbit/vosk-aarch64-dylib-osx/raw/main/dist/vosk-0.3.75-pi-aarch64/libvosk.so) -- ELF aarch64, OpenBLAS

See the corresponding `buildinfo.md` in each folder for sha256 hashes and version details.

If these versions work for you, skip straight to [Using the dylib](#using-the-dylib).

## Build from source

### Requirements

- macOS on Apple Silicon (arm64)
- Xcode Command Line Tools
- Homebrew packages: `automake`, `autoconf`, `libtool`, `wget`
- Docker Desktop (only needed for the Raspberry Pi build)

```
xcode-select --install
brew install automake autoconf libtool wget
```

### Clone and initialize

```
git clone --recurse-submodules https://github.com/whit3rabbit/vosk-aarch64-dylib-osx.git
cd vosk-aarch64-dylib-osx
```

If you already cloned without `--recurse-submodules`:

```
git submodule update --init
```

### Updating submodules to latest upstream

The kaldi submodule tracks the `vosk` branch. Pull the latest from both submodules:

```
git submodule update --remote
```

Review the changes, then commit the updated pointers:

```
git add kaldi vosk-api
git commit -m "Update kaldi and vosk-api submodules to latest upstream"
```

To update only one:

```
git submodule update --remote kaldi
# or
git submodule update --remote vosk-api
```

### macOS build (Apple Silicon)

```
./build-osx.sh
```

Uses Apple's Accelerate framework (not OpenBLAS). The script handles submodule init, patching, building OpenFST + kaldi + vosk, and restores all patched files on exit.

**Output:**
- `libvosk.dylib` in the project root
- `dist/vosk-<version>-osx-arm64/libvosk.dylib` with `buildinfo.md`

### Raspberry Pi build (Linux aarch64)

Requires Docker Desktop. On Apple Silicon the arm64 container runs natively -- no QEMU needed.

```
./build-pi.sh
```

Builds inside a Debian Bookworm arm64 container using OpenBLAS with `DYNAMIC_ARCH=1`. First run is slow (compiles everything from source). Subsequent runs use Docker layer cache.

**Output:**
- `dist/vosk-<version>-pi-aarch64/libvosk.so` with `buildinfo.md`

**Transfer to Pi:**

```
scp dist/vosk-*-pi-aarch64/libvosk.so pi@<PI_IP>:/usr/local/lib/
ssh pi@<PI_IP> sudo ldconfig
```

## Using the library

The C header (`vosk-api/src/vosk_api.h`) defines the full API. All language integrations link against the same `libvosk.dylib` (macOS) or `libvosk.so` (Linux).

You need a [vosk model](https://alphacephei.com/vosk/models) downloaded and extracted somewhere accessible.

### C / C++

Copy `vosk_api.h` and `libvosk.dylib` into your project. Compile and link directly:

```
clang -I. -L. -lvosk -rpath @executable_path test_vosk.c -o test_vosk
```

Minimal example (from `vosk-api/c/test_vosk.c`):

```c
#include <vosk_api.h>
#include <stdio.h>

int main() {
    VoskModel *model = vosk_model_new("model");
    VoskRecognizer *rec = vosk_recognizer_new(model, 16000.0);

    FILE *wavin = fopen("test.wav", "rb");
    fseek(wavin, 44, SEEK_SET);  // skip WAV header

    char buf[3200];
    while (!feof(wavin)) {
        int nread = fread(buf, 1, sizeof(buf), wavin);
        if (vosk_recognizer_accept_waveform(rec, buf, nread))
            printf("%s\n", vosk_recognizer_result(rec));
        else
            printf("%s\n", vosk_recognizer_partial_result(rec));
    }
    printf("%s\n", vosk_recognizer_final_result(rec));

    vosk_recognizer_free(rec);
    vosk_model_free(model);
    fclose(wavin);
}
```

### Rust

The [vosk](https://crates.io/crates/vosk) crate (by [Bear-03/vosk-rs](https://github.com/Bear-03/vosk-rs)) provides safe Rust bindings. It expects `libvosk` to be findable at link time.

**Option 1: Environment variable**

```
VOSK_PATH=/path/to/dir/containing/libvosk cargo build
```

**Option 2: build.rs**

If you want to hardcode the path or bundle the dylib with your project, add a `build.rs`:

```rust
fn main() {
    println!("cargo:rustc-link-search=native={}", "/path/to/libvosk/dir");
    println!("cargo:rustc-link-lib=dylib=vosk");
}
```

At runtime the dylib must be findable. Set `DYLD_LIBRARY_PATH` or use `install_name_tool`:

```
install_name_tool -add_rpath /path/to/libvosk/dir target/debug/your_binary
```

**Cargo.toml:**

```toml
[dependencies]
vosk = "0.2"
```

**Example:**

```rust
use vosk::{Model, Recognizer};
use std::fs::File;
use std::io::Read;

fn main() {
    let model = Model::new("model").expect("Could not create model");
    let mut rec = Recognizer::new(&model, 16000.0).expect("Could not create recognizer");

    let mut f = File::open("test.wav").unwrap();
    let mut buf = vec![0u8; 44]; // skip WAV header
    f.read_exact(&mut buf).unwrap();

    let mut buf = [0u8; 3200];
    while let Ok(n) = f.read(&mut buf) {
        if n == 0 { break; }
        rec.accept_waveform(&buf[..n]);
    }
    println!("{}", rec.final_result().single().unwrap().text);
}
```

### Python

The `vosk` pip package bundles its own binary, but it does not ship a macOS arm64 build. To use the one from this repo, copy `libvosk.dylib` into the installed vosk package directory:

```
pip install vosk
cp libvosk.dylib "$(python -c 'import vosk, os; print(os.path.dirname(vosk.__file__))')/libvosk.dylib"
```

Note: the upstream Python binding loads `libvosk.dyld` on macOS (a typo in their code -- it should be `.dylib`). You may need to either symlink or patch `vosk/__init__.py` to fix the extension:

```
cd "$(python -c 'import vosk, os; print(os.path.dirname(vosk.__file__))')"
ln -sf libvosk.dylib libvosk.dyld
```

**Example:**

```python
import vosk
import wave
import json

model = vosk.Model("model")
wf = wave.open("test.wav", "rb")
rec = vosk.KaldiRecognizer(model, wf.getframerate())

while True:
    data = wf.readframes(4000)
    if len(data) == 0:
        break
    if rec.AcceptWaveform(data):
        print(json.loads(rec.Result()))

print(json.loads(rec.FinalResult()))
```

### Go

The vosk-api Go binding uses cgo and links directly against `libvosk`. Point it at the library and header:

```
export CGO_LDFLAGS="-L/path/to/libvosk/dir -lvosk"
export CGO_CPPFLAGS="-I/path/to/vosk-api/src"
export DYLD_LIBRARY_PATH="/path/to/libvosk/dir"
go build
```

See `vosk-api/go/example/` for a full working example.

### Node.js

The vosk-api Node.js binding uses `ffi-napi`. Install the package and point it at the library:

```
npm install vosk ffi-napi ref-napi
```

Set `DYLD_LIBRARY_PATH` so `ffi-napi` can find the dylib at runtime:

```
DYLD_LIBRARY_PATH=/path/to/libvosk/dir node your_script.js
```

See `vosk-api/nodejs/` for the full binding code and examples.

### Other languages

Any language with a C FFI can call `libvosk`. The pattern is always the same:

1. Copy `libvosk.dylib` (or `.so`) somewhere your runtime can find it
2. Declare the functions from `vosk_api.h` using your language's FFI mechanism
3. Set `DYLD_LIBRARY_PATH` (macOS) or `LD_LIBRARY_PATH` (Linux), or configure rpath

The vosk-api repo has bindings for C#, Java, Kotlin, and Ruby under `vosk-api/` if you need a reference.

### Verification (macOS)

```
file libvosk.dylib
# Mach-O 64-bit dynamically linked shared library arm64

otool -L libvosk.dylib
# should show system libs and Accelerate framework only

nm -gU libvosk.dylib | grep vosk
# should show exported vosk API symbols
```

### Verification (Pi)

```
file /usr/local/lib/libvosk.so
# ELF 64-bit LSB shared object, ARM aarch64

ldd /usr/local/lib/libvosk.so
# should show libopenblas, libstdc++, libm, libc, etc.
```

## What gets patched

Both build scripts apply temporary patches to upstream submodule files and restore them on exit (via `trap EXIT`):

| File | Patch | Why |
|------|-------|-----|
| `kaldi/src/makefiles/darwin.mk` | Remove `-msse -msse2` | x86-only flags, not valid on ARM64 (macOS build only) |
| `kaldi/tools/Makefile` | Remove `-msse -msse2` from `openfst_add_CXXFLAGS` | Same issue, affects OpenFST compilation |
| `vosk-api/src/Makefile` | Replace `--shared -s` with `-dynamiclib` | Apple ld does not support `-s` flag (macOS build only) |

## Troubleshooting

- **"Missing brew dependencies"** -- run `brew install automake autoconf libtool wget`
- **"Docker is not running"** -- start Docker Desktop before running `build-pi.sh`
- **SSE-related compiler errors** -- the build scripts should patch these out; if you see them, check that the submodule sources match expected upstream
- **Linker errors about `-s` flag** -- ensure the vosk Makefile patch applied (macOS build replaces `--shared -s` with `-dynamiclib`)
- **"library not found" at runtime (macOS)** -- set `DYLD_LIBRARY_PATH` or configure `@rpath` as shown above
- **"library not found" at runtime (Pi)** -- run `sudo ldconfig` after copying `libvosk.so` to `/usr/local/lib/`
- **OpenBLAS warning during macOS build** -- this is noise from `check_dependencies.sh`; the macOS build uses Accelerate, not OpenBLAS

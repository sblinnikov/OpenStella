# Building Trefor with CMake

This directory contains a CMake build configuration for the original Trefor C
sources.  The build uses out-of-source directories, so generated files and
binaries are not written into the source tree.

## Requirements

- CMake 3.10 or newer
- A C compiler
- Perl with the standard `Test::More` module (for tests)

## Configure and build

From this directory, create a separate build directory and configure the
project:

```sh
cmake -S . -B build
```

Build the default targets:

```sh
cmake --build build
```

The default build produces:

- `trf`
- `trefor`
- `trefor95`
- `treforifc`

The `BUILD_TREFOR_VARIANTS` option controls the `trefor95` and `treforifc`
targets. It defaults to `ON`, preserving the full default build. Set it to
`OFF` to build only `trf` and `trefor`:

```sh
cmake -S . -B build -DBUILD_TREFOR_VARIANTS=OFF
```

You can also build only the legacy target groups:

```sh
cmake --build build --target all95
cmake --build build --target allifc
```

The configuration header generator can be run separately with:

```sh
cmake --build build --target conf
```

Generated headers are written to the build directory:

- `chargen.h`
- `pass1dep.h`
- `pass2dep.h`
- `align.h`

## C language standard

The code is pre-C99, so the CMake configuration uses `gnu89` by default.  This
is set by the cache variable `TREFOR_C_STANDARD` and can be changed when
upgrading the source:

```sh
cmake -S . -B build -DTREFOR_C_STANDARD=gnu99
cmake --build build
```

Use a compiler-supported standard name, such as `gnu11`, `c11`, or `c99`.

The legacy Unix and pointer configuration macros `unix` and `POINTER` are also
defined automatically, matching the original makefile.

## Language golden tests

The Perl `Test::More` runner executes each `tests/golden/*.trf` fixture through
the built `trefor` executable and compares its output to the matching
`*.expected.f`. CRLF line endings are normalized during comparison. Run just
this suite with:

```sh
ctest --test-dir build -R trefor_golden --output-on-failure
```

You can also run the script directly through `prove`:

```sh
TREFOR_BIN=build/trefor prove -v tests/run_golden.t
```

`TREFOR_GOLDEN_DIR` can override the default fixture directory when running the
script directly. CTest passes both paths explicitly.
The feature-to-fixture matrix is in [tests/COVERAGE.md](tests/COVERAGE.md).
The golden tests are also included in the sanitizer CTest run below.

## Valgrind

The optional `ENABLE_VALGRIND` setting runs corpus and golden tests through
Valgrind with full leak checking and origin tracking. It disables
`ENABLE_SANITIZERS`, since Valgrind and compiler sanitizers should not be used
together, and builds with debug symbols and no optimization:

```sh
cmake -S . -B build-valgrind -DENABLE_VALGRIND=ON
cmake --build build-valgrind
ctest --test-dir build-valgrind --output-on-failure
```

CMake uses the system `valgrind` when available. If it is unavailable, the
tests use `tests/tools/valgrind-mock`, which checks the test-command wiring but
does not detect memory errors. Use a real Valgrind installation for memory
analysis.

## Sanitizers and corpus tests

The optional `ENABLE_SANITIZERS` setting instruments the C targets with
AddressSanitizer and UndefinedBehaviorSanitizer when using GCC or Clang. It is
off by default. From this directory, configure a separate sanitizer build and
build it with:

```sh
cmake -B build-asan \
  -DENABLE_SANITIZERS=ON \
  -DCMAKE_BUILD_TYPE=RelWithDebInfo
cmake --build build-asan
```

Run the sanitizer corpus and language golden tests with:

```sh
ctest --test-dir build-asan --output-on-failure
```

With `BUILD_TREFOR_VARIANTS=ON`, CTest runs the corpus and Perl golden suite
against `trefor`, `trefor95`, and `treforifc`. With it `OFF`, tests run against
`trefor` only. Corpus inputs and generated outputs are isolated in separate
build-tree directories for each executable. Sanitizer diagnostics and abnormal process
termination fail the corresponding corpus test; normal Trefor syntax-error
return codes are allowed for intentionally malformed corpus files. The tests
set the following diagnostic options automatically:

```sh
ASAN_OPTIONS=detect_leaks=1:halt_on_error=0:print_stacktrace=1
UBSAN_OPTIONS=print_stacktrace=1:halt_on_error=0
```

Leak detection is enabled on Linux. It is disabled on platforms where the
compiler's AddressSanitizer runtime does not support LeakSanitizer.

The corpus generator creates 72 valid, malformed, boundary, and stress inputs,
including regression cases for fixed-buffer limits. Some boundary tests
intentionally fail CTest when ASan/UBSan detects a pre-existing out-of-bounds
access; see [tests/BUFFER_AUDIT.md](tests/BUFFER_AUDIT.md) for the audited
limits and current findings. Recreate the corpus with Python 3 if needed:

```sh
python3 tests/generate_corpus.py
```

The language examples and syntax patterns are based on `trefor.html`.

## Install

To install the executables in a selected prefix:

```sh
cmake -S . -B build -DCMAKE_INSTALL_PREFIX=/usr/local
cmake --build build
cmake --install build
```

The `trf`, `trefor`, `trefor95`, and `treforifc` executables are installed in
the prefix's `bin` directory.

## Clean rebuild

Because CMake writes build files only in the selected build directory, remove
that directory to clean the CMake build:

```sh
cmake -E remove_directory build
cmake -S . -B build
cmake --build build
```

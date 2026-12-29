#!/usr/bin/env bash
#
# mayhem/build.sh — build DuckDB with the postgres_scanner extension linked in statically, the two
# libFuzzer harnesses (+ standalone reproducers), and a clean (unsanitized) DuckDB shell for test.sh.
#
# DuckDB, extension-ci-tools and database-connector are git submodules upstream; the CI checkout does
# not populate them, so the Dockerfile caches each at its pinned commit under /opt/toolchains/deps and
# this script builds from there (no network). libpq 18 is built from source into deps/postgresql-18.1.
set -euo pipefail

[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"
DEPS=/opt/toolchains/deps
DDB=$DEPS/duckdb-7a68f047/src
DCON=$DEPS/database-connector-37be30ff/src
PG=$DEPS/postgresql-18.1
GIT_DESCRIBE=v1.5.0-0-g7a68f04   # the tarball has no .git; DuckDB needs a version string

# The extension's CMakeLists expects ./database-connector next to it. Stage a copy of the extension
# (build/ is gitignored, so `git clean -ffdX` wipes and this step recreates it).
EXT=$SRC/build/ext
mkdir -p "$EXT"
rm -rf "$EXT/src"
cp -a CMakeLists.txt src "$EXT/"
ln -sfn "$DCON" "$EXT/database-connector"
printf 'duckdb_extension_load(postgres_scanner SOURCE_DIR %s)\nduckdb_extension_statically_link(postgres_scanner)\n' "$EXT" > "$SRC/build/ext_config.cmake"

COMMON=(-G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo -DENABLE_JEMALLOC=0
  -DDUCKDB_EXTENSION_CONFIGS="$SRC/build/ext_config.cmake" -DBUILD_EXTENSIONS=
  -DBUILD_UNITTESTS=0 -DENABLE_UNITTEST_CPP_TESTS=0 -DBUILD_SHELL=0 -DBUILD_BENCHMARKS=0
  -DPostgreSQL_INCLUDE_DIR="$PG/include" -DPostgreSQL_TYPE_INCLUDE_DIR="$PG/include"
  -DPostgreSQL_LIBRARY_RELEASE="$PG/lib/libpq.a" -DOVERRIDE_GIT_DESCRIBE="$GIT_DESCRIBE" -DDISABLE_UNITY=0)

# 1) Sanitized + SanCov-instrumented build (the fuzzed code: DuckDB core + the extension).
FZ="$SANITIZER_FLAGS $DEBUG_FLAGS -fsanitize=fuzzer-no-link"
cmake -S "$DDB" -B "$SRC/build/fuzz" "${COMMON[@]}" \
  -DCMAKE_C_FLAGS="$FZ" -DCMAKE_CXX_FLAGS="$FZ" \
  -DCMAKE_C_FLAGS_RELWITHDEBINFO=-O1 -DCMAKE_CXX_FLAGS_RELWITHDEBINFO=-O1
cmake --build "$SRC/build/fuzz" -j"$MAYHEM_JOBS" --target duckdb_static postgres_scanner_extension core_functions_extension \
  parquet_extension json_extension icu_extension duckdb_httplib duckdb_loadable_extensions \
  duckdb_local_extension_repository duckdb_cpp_api duckdb_fmt duckdb_fsst duckdb_hyperloglog duckdb_mbedtls \
  duckdb_re2 duckdb_skiplistlib duckdb_utf8proc duckdb_yyjson duckdb_zstd


# 2) Harnesses: DuckDB + extensions linked statically (the generated loader registers postgres_scanner
#    before main; archives go in one group so order does not matter).
B=$SRC/build/fuzz
mkdir -p "$SRC/build/obj"
mapfile -t ARCHIVES < <(find "$B" -name '*.a' ! -name 'libduckdb_shell.a' | sort)
FLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS -O1"
$CC $FLAGS -fsanitize=fuzzer-no-link -I"$DDB/src/include" -c "$B/src/duckdb_static_extension_loader.c" -o "$SRC/build/obj/loader.o"
$CXX $FLAGS -std=c++17 -c "$DDB/extension/loader/static_extension_autoregister.cpp" -o "$SRC/build/obj/autoreg.o"
$CXX $FLAGS -std=c++17 -c "$SRC/mayhem/lsan_off.cc" -o "$SRC/build/obj/lsan_off.o"
$CC $FLAGS -c "$STANDALONE_FUZZ_MAIN" -o "$SRC/build/obj/standalone_main.o"
LINKLIBS=(-Wl,--start-group "${ARCHIVES[@]}" -Wl,--end-group
  "$PG/lib/libpq.a" "$PG/lib/libpgcommon_shlib.a" "$PG/lib/libpgport_shlib.a" -lssl -lcrypto -lpthread -ldl -lm)
for h in fuzz_binary_read fuzz_hstore; do
  $CXX $FLAGS -std=c++17 -I"$DDB/src/include" -c "$SRC/mayhem/$h.cpp" -o "$SRC/build/obj/$h.o"
  $CXX $FLAGS $LIB_FUZZING_ENGINE "$SRC/build/obj/$h.o" "$SRC/build/obj/autoreg.o" "$SRC/build/obj/loader.o" \
    "$SRC/build/obj/lsan_off.o" "${LINKLIBS[@]}" -o "$SRC/$h"
  $CXX $FLAGS "$SRC/build/obj/$h.o" "$SRC/build/obj/autoreg.o" "$SRC/build/obj/loader.o" \
    "$SRC/build/obj/lsan_off.o" "$SRC/build/obj/standalone_main.o" "${LINKLIBS[@]}" -o "$SRC/$h-standalone"
done

# 3) The functional oracle (mayhem/test.sh) runs mayhem/pg_sql (a tiny SQL runner over the same DuckDB +
#    extension archives) on known-answer PGCOPY files. It reuses the sanitized archives: a second full
#    DuckDB build would double the build time for no extra coverage of the extension.
$CXX $FLAGS -std=c++17 -I"$DDB/src/include" "$SRC/mayhem/pg_sql.cpp" "$SRC/build/obj/autoreg.o" \
  "$SRC/build/obj/loader.o" "$SRC/build/obj/lsan_off.o" "${LINKLIBS[@]}" -o "$SRC/pg_sql"
echo "build.sh: done"

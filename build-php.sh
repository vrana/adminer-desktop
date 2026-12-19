#!/bin/sh
# Build the static PHP for the system it runs on into cache/static-php/OS-ARCH/VERSION/, which build.php packs.
# Runs on x86_64 Linux (WSL works), on Apple Silicon macOS, where .github/workflows/build-php.yml runs it, and in Git Bash on Windows, which is not used (see CLAUDE.md).
# static-php-cli installs its build dependencies, with sudo on Linux; on Windows it needs Visual Studio.
# Set GITHUB_TOKEN if GitHub refuses the downloads, it allows 60 anonymous API requests an hour.
set -e
root=$(cd "$(dirname "$0")" && pwd)
branch=$(sed -n "s/^const PHP_BRANCH = '\(.*\)';/\1/p" "$root/build.php")
# what Adminer uses besides the core, zlib is for gzip exports, openssl for HTTPS of the plugin drivers and TLS of Redis and MySQL
# not iconv, which Adminer uses only for importing UTF-16 files: its GNU libiconv is LGPL, which asks to allow relinking a static binary
extensions=session,mysqli,mysqlnd,openssl,pgsql,sqlite3,zlib
# the downloaded sources, kept between runs; deleting the folder fetches the newest ones, e.g. a new PHP release
export DOWNLOAD_PATH="$root/cache/spc-downloads"
case "$(uname -s)-$(uname -m)" in
	Linux-x86_64)
		platform=linux-x86_64; spc=spc-linux-x86_64.tar.gz
		# StaticPHP 3 builds by zig with -O3 by default, a static-pie binary of 21.0 MB (5.8 MB in xz);
		# musl-gcc with -Os makes a static one of 14.3 MB (4.2 MB in xz), 13.2 MB (3.9 MB in xz) without the unwind tables, which PHP does not use
		export SPC_TOOLCHAIN='StaticPHP\Toolchain\MuslToolchain'
		export SPC_DEFAULT_CFLAGS='-fPIC -Os -ffunction-sections -fdata-sections -fno-unwind-tables -fno-asynchronous-unwind-tables'
		# SQLite's configure compiles its jimsh0 by the system's cc, which fails with the toolchain's LIBRARY_PATH of musl
		export CC_FOR_BUILD=x86_64-linux-musl-gcc
		;;
	Darwin-arm64)
		platform=macos-arm64; spc=spc-macos-aarch64.tar.gz
		# StaticPHP 3 compiles with -O3 by default: its PHP 8.5.14 was 17.9 MB, with -Os 16.0 MB
		export SPC_DEFAULT_CFLAGS='--target=arm64-apple-darwin -Os -ffunction-sections -fdata-sections'
		;;
	MINGW64_NT*-x86_64 | MSYS_NT*-x86_64)
		platform=windows-x64; spc=spc-windows-x64.exe
		# sqlsrv imports only Windows' ODBC32.dll, which finds Microsoft's ODBC driver when connecting
		extensions="$extensions,sqlsrv"
		# static-php-cli runs tar with C:\ paths, which Git's GNU tar reads as a remote host; Windows' own tar is bsdtar
		PATH="$(cygpath -u "$SYSTEMROOT")/System32:$PATH"
		DOWNLOAD_PATH=$(cygpath -m "$DOWNLOAD_PATH") # for spc.exe, a Windows program
		;;
	*) echo "Unsupported system $(uname -s)-$(uname -m)." >&2; exit 1 ;;
esac
# the build outside /mnt/c in WSL, where compiling would be slow
work=/tmp/adminer-spc
mkdir -p $work
cd $work
curl -fsSL -o "$spc" "https://github.com/crazywhalecc/static-php-cli/releases/latest/download/$spc"
case "$spc" in
	*.tar.gz) tar -xzf "$spc" ;;
	*.exe) mv "$spc" spc.exe ;;
esac
./spc doctor --auto-fix --no-ansi --no-motd
# the libraries built by a previous run would be linked again, also those of another toolchain
./spc reset --yes --no-ansi --no-motd
./spc build "$extensions" --build-cli --dl-with-php="$branch" --dl-prefer-binary --no-ansi --no-motd
php=$(ls buildroot/bin/php buildroot/bin/php.exe 2>/dev/null | head -1)
version=$("$php" -n -r 'echo PHP_VERSION;')
target="$root/cache/static-php/$platform/$version"
rm -rf "$target"
mkdir -p "$target/license"
cp "$php" "$target/"
# the licenses of what is linked in; static-php-cli also writes those of libedit, ncurses and libxml2,
# which PostgreSQL's package brings to the linker but libpq does not use,
# and its dump-license of StaticPHP 3.0.1 does not find its own texts of PostgreSQL, SQLite and zlib
rm -rf license
./spc dump-license php-src,openssl --dump-dir=license --no-ansi --no-motd
cp license/php-src_LICENSE.txt license/openssl_LICENSE.txt "$target/license/"
cp source/postgresql/COPYRIGHT "$target/license/postgresql_LICENSE.txt"
cp source/zlib/LICENSE "$target/license/zlib_LICENSE.txt"
sed -n '4,9s/^\*\* \{0,1\}//p' source/sqlite/sqlite3.h > "$target/license/sqlite_LICENSE.txt"
grep -q 'disclaims copyright' "$target/license/sqlite_LICENSE.txt"
echo "$target"

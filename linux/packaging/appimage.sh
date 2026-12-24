#!/bin/sh
# Packs the finished build into build/hosteditor-x86_64.AppImage.
# Run it through `make appimage`, which builds first.
set -eu

root=$(cd "$(dirname "$0")/../.." && pwd)
tools=$root/build/appimage-tools
mkdir -p "$tools"
# A new folder each time, so nothing from an earlier build gets packed.
app=$(mktemp -d "$root/build/AppDir.XXXXXX")
chmod 755 "$app"

# download <url> <sha256> <file>
download() {
  if ! echo "$2  $3" | sha256sum --check --status 2>/dev/null; then
    curl -fsSL --retry 3 -o "$3" "$1"
    echo "$2  $3" | sha256sum --check --quiet
  fi
}
github=https://github.com/AppImage
download $github/appimagetool/releases/download/1.9.1/appimagetool-x86_64.AppImage \
  ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0 "$tools/appimagetool"
download $github/type2-runtime/releases/download/20251108/runtime-x86_64 \
  2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d "$tools/runtime"
chmod +x "$tools/appimagetool"

mkdir -p "$app/usr/lib/hosteditor"
cp -r "$root/build/linux/x64/release/bundle/." "$app/usr/lib/hosteditor/"

# certutil, so that users need not install it. NSS loads some of its libraries
# by name, so ldd does not list them all.
tools_dir=$app/usr/lib/nss
certutil=$(command -v certutil)
install -Dm755 "$certutil" "$tools_dir/certutil"
nss=$(dirname "$(ldd "$certutil" | awk '$1 == "libnss3.so" { print $3 }')")
for lib in nss3 nssutil3 smime3 ssl3 plds4 plc4 nspr4 softokn3 freebl3 freeblpriv3; do
  for dir in "$nss" "$nss/nss"; do
    if [ -e "$dir/lib$lib.so" ]; then cp -L "$dir/lib$lib.so" "$tools_dir/"; fi
  done
done
cp -L "$(ldd "$tools_dir/libsoftokn3.so" | awk '$1 ~ /^libsqlite3/ { print $3 }')" "$tools_dir/"

install -Dm755 "$root/helper/build/hosteditor-helper" "$app/usr/libexec/hosteditor-helper"
sed 's|^Exec=.*|Exec=hosteditor|' "$root/linux/packaging/hosteditor.desktop" > "$app/hosteditor.desktop"
cp "$root/assets/hosteditor-logo.png" "$app/hosteditor.png"
cat > "$app/AppRun" <<'RUN'
#!/bin/sh
exec "$(dirname "$(readlink -f "$0")")/usr/lib/hosteditor/hosteditor" "$@"
RUN
chmod 755 "$app/AppRun"

# Extracting instead of mounting: build machines often have no FUSE.
ARCH=x86_64 "$tools/appimagetool" --appimage-extract-and-run --no-appstream \
  --runtime-file "$tools/runtime" "$app" "$root/build/hosteditor-x86_64.AppImage"

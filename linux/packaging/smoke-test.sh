#!/bin/sh
# Runs the AppImage on a clean system and opens a domain through it. Meant for
# a throwaway container: smoke-test.sh <AppImage>
set -eu
appimage=$(realpath "$1")

if command -v apt-get > /dev/null; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends xvfb xauth libgtk-3-0 libgl1 libegl1 libgles2 openssl curl python3 procps > /dev/null
else
  dnf install -y -q xorg-x11-server-Xvfb xauth gtk3 mesa-libGL mesa-libEGL libglvnd-gles openssl curl python3 procps-ng > /dev/null
fi
if command -v certutil > /dev/null; then echo 'certutil is installed, so this would not test the bundled one'; exit 1; fi

work=$(mktemp -d)
cd "$work"
mkdir -p site home/.config/hosteditor
echo 'local site' > site/index.html
python3 -m http.server --directory site 8080 > /dev/null 2>&1 &
echo '127.0.0.1 localhost' > hosts
echo '[{"id":1,"hostname":"www.example.com","target":"127.0.0.1","port":8080,"active":true}]' > home/.config/hosteditor/hosts.json

HOME=$work/home HOSTEDITOR_TARGET_HOSTS=$work/hosts HOSTEDITOR_HELPER_DIRECT=1 LIBGL_ALWAYS_SOFTWARE=1 \
  xvfb-run -a "$appimage" --appimage-extract-and-run > app.log 2>&1 &

for _ in $(seq 60); do
  if grep -q example.com hosts; then break; fi
  sleep 0.5
done
if ! grep -q example.com hosts; then echo 'FAIL: the app did not apply the rule'; cat app.log; exit 1; fi

certs=$work/home/.config/hosteditor/certs
curl -sS --cacert "$certs/ca.pem" --resolve www.example.com:443:127.0.0.1 https://www.example.com/ | grep -q 'local site'
curl -sS --resolve www.example.com:80:127.0.0.1 http://www.example.com/ | grep -q 'local site'

# The certificate tool from the AppImage.
"$appimage" --appimage-extract > /dev/null
tools=$work/squashfs-root/usr/lib/nss
mkdir store
LD_LIBRARY_PATH=$tools "$tools/certutil" -N -d "sql:$work/store" --empty-password
LD_LIBRARY_PATH=$tools "$tools/certutil" -A -d "sql:$work/store" -n test -t C,, -i "$certs/ca.pem"
LD_LIBRARY_PATH=$tools "$tools/certutil" -L -d "sql:$work/store" -n test > /dev/null

pkill -9 -f usr/lib/hosteditor/hosteditor
sleep 2
if grep -q example.com hosts; then echo 'FAIL: the rule stayed after the app was gone'; exit 1; fi
echo "PASS: $(. /etc/os-release; echo "$PRETTY_NAME")"
